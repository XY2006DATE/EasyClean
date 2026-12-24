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

    @concurrent
    static func findProjectArtifacts(in roots: [URL]) async -> [CleanItem] {
        var results: [CleanItem] = []
        var seen = Set<String>()
        let fm = FileManager.default

        for root in roots {
            if Task.isCancelled { break }
            DiskUsage.walk(root.path, options: FTS_PHYSICAL | FTS_NOCHDIR | FTS_NOSTAT_TYPE) { entry in
                if Task.isCancelled { return .stop }
                guard Int32(entry.pointee.fts_info) == FTS_D else { return .next }
                let level = Int(entry.pointee.fts_level)
                if level == 0 { return .next }
                if level > maxDepth { return .skip }

                let path = String(cString: entry.pointee.fts_path)
                let name = (path as NSString).lastPathComponent

                if Rules.artifactNames.contains(name) {
                    let parent = (path as NSString).deletingLastPathComponent
                    if let rule = matchRule(name: name, path: path, parent: parent, fm: fm) {
                        if seen.insert(path).inserted {
                            results.append(makeProjectItem(path: path, parent: parent, rule: rule, fm: fm))
                        }
                        return .skip
                    }
                }

                if Rules.skipDirectories.contains(name) { return .skip }
                if name.hasPrefix(".") { return .skip }
                if packageSuffixes.contains(where: { name.hasSuffix($0) }) { return .skip }
                return .next
            }
        }
        return results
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
