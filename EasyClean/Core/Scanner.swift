//
//  Scanner.swift
//  EasyClean
//
//  发现可清理的条目。只负责"找"，大小在之后并行计算。
//

import Darwin
import Foundation

nonisolated enum Scanner {
    /// 进入项目目录时的最大深度，避免在巨大的目录树里无休止地遍历。
    static let maxDepth = 10

    /// 这些后缀的目录是 macOS 包（App、照片图库等），不进入。
    private static let packageSuffixes = [
        ".app", ".photoslibrary", ".musiclibrary", ".tvlibrary", ".bundle",
        ".framework", ".xcarchive", ".xcodeproj", ".xcworkspace", ".playground",
    ]

    // MARK: 项目依赖

    /// 扫描项目产物。每个扫描目录下的一级子目录并行遍历，找到一批就推送一批，
    /// 界面不用等全部扫完才出结果。
    static func projectArtifacts(in roots: [URL]) -> AsyncStream<[CleanItem]> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                let jobs = subtreeJobs(for: normalized(roots))
                await withTaskGroup(of: Void.self) { group in
                    var pending = jobs[...]
                    func startNext() {
                        guard let job = pending.popFirst() else { return }
                        group.addTask {
                            let found = scanSubtree(job)
                            let kept = found.filter { !isTrackedByGit($0.url.path) }
                            if !kept.isEmpty { continuation.yield(kept) }
                        }
                    }
                    for _ in 0..<max(4, ProcessInfo.processInfo.activeProcessorCount) { startNext() }
                    for await _ in group {
                        if Task.isCancelled { group.cancelAll(); break }
                        startNext()
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private struct SubtreeJob: Sendable {
        let path: String
        /// 子树根本身相对扫描根的深度。
        let baseLevel: Int
    }

    /// 去掉被其他扫描目录包含的目录（比如同时添加了 ~ 和 ~/Desktop）。
    private static func normalized(_ roots: [URL]) -> [URL] {
        let paths = roots.map { $0.standardizedFileURL.path }
        return roots.enumerated().filter { index, _ in
            let path = paths[index]
            return !paths.enumerated().contains { other, candidate in
                other != index && candidate != path && path.hasPrefix(candidate + "/")
            }
        }.map(\.element)
    }

    /// 把每个扫描根拆成一级子目录，便于并行。扫描根下直接命中的产物单独作为一个只含自身的任务。
    private static func subtreeJobs(for roots: [URL]) -> [SubtreeJob] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.standardizedFileURL.path
        var jobs: [SubtreeJob] = []
        for root in roots {
            let rootPath = root.standardizedFileURL.path
            guard let children = try? fm.contentsOfDirectory(atPath: rootPath) else { continue }
            for name in children {
                let path = (rootPath as NSString).appendingPathComponent(name)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
                if rootPath == home, Rules.skipInHome.contains(name) { continue }
                if !Rules.artifactNames.contains(name), shouldSkip(name) { continue }
                jobs.append(SubtreeJob(path: path, baseLevel: 1))
            }
        }
        return jobs
    }

    private static func shouldSkip(_ name: String) -> Bool {
        Rules.skipDirectories.contains(name)
            || name.hasPrefix(".")
            || packageSuffixes.contains(where: { name.hasSuffix($0) })
    }

    private static func scanSubtree(_ job: SubtreeJob) -> [CleanItem] {
        var results: [CleanItem] = []
        let fm = FileManager.default
        DiskUsage.walk(job.path, options: FTS_PHYSICAL | FTS_NOCHDIR | FTS_NOSTAT_TYPE) { entry in
            if Task.isCancelled { return .stop }
            guard Int32(entry.pointee.fts_info) == FTS_D else { return .next }
            let level = Int(entry.pointee.fts_level) + job.baseLevel
            if level > maxDepth { return .skip }

            let path = String(cString: entry.pointee.fts_path)
            let name = (path as NSString).lastPathComponent

            if Rules.artifactNames.contains(name) {
                let parent = (path as NSString).deletingLastPathComponent
                if let rule = matchRule(name: name, path: path, parent: parent, fm: fm) {
                    results.append(makeProjectItem(path: path, parent: parent, rule: rule, fm: fm))
                    return .skip
                }
            }
            if name == "volumes", isDockerVolumes(path, fm: fm) { return .skip }
            return shouldSkip(name) ? .skip : .next
        }
        return results
    }

    /// docker compose 挂载的数据卷（如 dify/docker/volumes）是服务的运行数据，
    /// 里面的 .venv、node_modules 由容器管理，删除会破坏服务。
    private static func isDockerVolumes(_ path: String, fm: FileManager) -> Bool {
        let parent = (path as NSString).deletingLastPathComponent
        return ["docker-compose.yml", "docker-compose.yaml", "compose.yml", "compose.yaml"].contains {
            fm.fileExists(atPath: (parent as NSString).appendingPathComponent($0))
        }
    }

    /// 目录在 git 仓库里且没有被 .gitignore 忽略，说明它是提交进仓库的源码
    /// （例如 Chromium 里自带的 node_modules），不是可以重新生成的产物。
    static func isTrackedByGit(_ path: String) -> Bool {
        guard Shell.hasDeveloperTools, isInsideGitRepo(path) else { return false }
        let parent = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        guard let output = Shell.run("/usr/bin/git", ["-C", parent, "check-ignore", "-q", "--", name]) else {
            return false
        }
        // 0：被忽略（是产物）；1：未被忽略（属于仓库）；128：出错，按产物处理。
        return output.status == 1
    }

    private static func isInsideGitRepo(_ path: String) -> Bool {
        var current = (path as NSString).deletingLastPathComponent
        let fm = FileManager.default
        while current.count > 1 {
            if fm.fileExists(atPath: (current as NSString).appendingPathComponent(".git")) { return true }
            current = (current as NSString).deletingLastPathComponent
        }
        return false
    }

    private static func matchRule(name: String, path: String, parent: String, fm: FileManager) -> ArtifactRule? {
        var parentListing: [String]?
        for rule in Rules.artifacts where rule.directory == name {
            if let inner = rule.mustContain,
               !fm.fileExists(atPath: (path as NSString).appendingPathComponent(inner)) {
                continue
            }
            if rule.markers.isEmpty && rule.markerSuffixes.isEmpty { return rule }
            if rule.markers.contains(where: { fm.fileExists(atPath: (parent as NSString).appendingPathComponent($0)) }) {
                return rule
            }
            if !rule.markerSuffixes.isEmpty {
                if parentListing == nil { parentListing = (try? fm.contentsOfDirectory(atPath: parent)) ?? [] }
                if parentListing!.contains(where: { file in rule.markerSuffixes.contains { file.hasSuffix($0) } }) {
                    return rule
                }
            }
        }
        return nil
    }

    private static func makeProjectItem(path: String, parent: String, rule: ArtifactRule, fm: FileManager) -> CleanItem {
        let parentURL = URL(fileURLWithPath: parent, isDirectory: true)
        // 用标记文件（package.json 等）和项目目录本身的修改时间估计"最近是否还在用"。
        var dates: [Date] = []
        for marker in rule.markers {
            let markerPath = (parent as NSString).appendingPathComponent(marker)
            if let date = (try? fm.attributesOfItem(atPath: markerPath))?[.modificationDate] as? Date {
                dates.append(date)
            }
        }
        if let date = (try? fm.attributesOfItem(atPath: parent))?[.modificationDate] as? Date {
            dates.append(date)
        }
        return CleanItem(
            url: URL(fileURLWithPath: path, isDirectory: true),
            title: parentURL.lastPathComponent,
            tag: "\(rule.ecosystem) · \(rule.directory)",
            detail: Format.abbreviatedPath(parentURL),
            lastModified: dates.max()
        )
    }

    // MARK: 开发缓存

    @concurrent
    static func findDevCaches() async -> [CleanItem] {
        let fm = FileManager.default
        return Rules.devCaches.compactMap { def in
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: def.url.path, isDirectory: &isDir), isDir.boolValue else { return nil }
            return CleanItem(
                url: def.url,
                title: def.name,
                tag: def.group,
                detail: def.note ?? Format.abbreviatedPath(def.url),
                caution: def.caution
            )
        }
    }

    // MARK: 应用缓存

    @concurrent
    static func findAppCaches() async -> [CleanItem] {
        let fm = FileManager.default
        let caches = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches", isDirectory: true)
        let covered = Set(Rules.devCaches.map { $0.url.standardizedFileURL.path })
        let ownBundle = Bundle.main.bundleIdentifier

        guard let children = try? fm.contentsOfDirectory(
            at: caches, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return children.compactMap { url in
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            guard values?.isDirectory == true else { return nil }
            let name = url.lastPathComponent
            if covered.contains(url.standardizedFileURL.path) || name == ownBundle { return nil }
            // 系统自身的缓存通常受保护，删除也会被立即重建，跳过以免误伤。
            let isSystem = name.hasPrefix("com.apple.") || name == "CloudKit" || name == "FamilyCircle"
            if isSystem { return nil }
            return CleanItem(
                url: url,
                title: displayName(forCacheFolder: name),
                tag: "缓存",
                detail: Format.abbreviatedPath(url),
                lastModified: values?.contentModificationDate
            )
        }
    }

    /// 尝试把 bundle id（如 com.google.Chrome）转换成应用名。
    private static func displayName(forCacheFolder name: String) -> String {
        if name.contains("."),
           let appURL = NSWorkspaceBridge.urlForApplication(bundleIdentifier: name) {
            return appURL.deletingPathExtension().lastPathComponent
        }
        return name
    }
}
