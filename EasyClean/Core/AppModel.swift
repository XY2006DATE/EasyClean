//
//  AppModel.swift
//  EasyClean
//

import Foundation
import Observation

@Observable
final class AppModel {
    var items: [CleanSection: [CleanItem]] = [:]
    var scanning: Set<CleanSection> = []
    var selection: Set<URL> = []
    var lastResult: CleanResult?
    var isCleaning = false
    var volume: (available: Int64, total: Int64)?

    /// 只显示这么多天没动过的项目（0 表示不过滤）。
    var minimumAgeDays: Int = 0 {
        didSet { UserDefaults.standard.set(minimumAgeDays, forKey: Keys.minAge) }
    }

    var moveToTrash: Bool = true {
        didSet { UserDefaults.standard.set(moveToTrash, forKey: Keys.trash) }
    }

    var projectRoots: [URL] = [] {
        didSet { UserDefaults.standard.set(projectRoots.map(\.path), forKey: Keys.roots) }
    }

    @ObservationIgnored private var scanTasks: [CleanSection: Task<Void, Never>] = [:]

    private enum Keys {
        static let roots = "projectRoots"
        static let trash = "moveToTrash"
        static let minAge = "minimumAgeDays"
    }

    init() {
        let defaults = UserDefaults.standard
        if let saved = defaults.stringArray(forKey: Keys.roots) {
            projectRoots = saved.map { URL(fileURLWithPath: $0, isDirectory: true) }
        } else {
            projectRoots = Self.defaultRoots()
        }
        if defaults.object(forKey: Keys.trash) != nil { moveToTrash = defaults.bool(forKey: Keys.trash) }
        minimumAgeDays = defaults.integer(forKey: Keys.minAge)
        refreshVolume()
    }

    static func defaultRoots() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = ["Developer", "Projects", "projects", "Code", "code", "workspace", "Workspace",
                          "src", "dev", "GitHub", "repos", "Desktop", "Documents"]
        var seen = Set<String>()
        return candidates.compactMap { name in
            let url = home.appendingPathComponent(name, isDirectory: true)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return nil }
            // 大小写不敏感的文件系统上 Projects 和 projects 是同一个目录。
            guard let real = try? url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath ?? url.path,
                  seen.insert(real.lowercased()).inserted else { return nil }
            return url
        }
    }

    // MARK: 派生数据

    func visibleItems(_ section: CleanSection) -> [CleanItem] {
        var list = items[section] ?? []
        if section == .projects, minimumAgeDays > 0 {
            let cutoff = Date().addingTimeInterval(-Double(minimumAgeDays) * 86_400)
            list = list.filter { ($0.lastModified ?? .distantPast) < cutoff }
        }
        return list.sorted { ($0.size ?? -1) > ($1.size ?? -1) }
    }

    func total(_ section: CleanSection) -> Int64 {
        visibleItems(section).reduce(0) { $0 + ($1.size ?? 0) }
    }

    func selectedItems(in section: CleanSection) -> [CleanItem] {
        visibleItems(section).filter { selection.contains($0.url) }
    }

    func selectedSize(in section: CleanSection) -> Int64 {
        selectedItems(in: section).reduce(0) { $0 + ($1.size ?? 0) }
    }

    func isMeasuring(_ section: CleanSection) -> Bool {
        (items[section] ?? []).contains { $0.size == nil }
    }

    // MARK: 扫描

    func scanAll() {
        CleanSection.allCases.forEach(scan)
    }

    func scan(_ section: CleanSection) {
        scanTasks[section]?.cancel()
        scanning.insert(section)
        let roots = projectRoots

        scanTasks[section] = Task {
            let found: [CleanItem]
            switch section {
            case .projects: found = await Scanner.findProjectArtifacts(in: roots)
            case .devCaches: found = await Scanner.findDevCaches()
            case .appCaches: found = await Scanner.findAppCaches()
            }
            guard !Task.isCancelled else { return }

            // 先把列表展示出来，再并行计算大小，结果逐个填入。
            let foundIDs = Set(found.map(\.url))
            selection.formIntersection(foundIDs.union(otherSectionIDs(section)))
            items[section] = found
            await measure(section, urls: found.map(\.url))
            guard !Task.isCancelled else { return }

            // 空目录没什么可清理的，去掉。
            items[section]?.removeAll { ($0.size ?? 0) < 4096 }
            scanning.remove(section)
            refreshVolume()
        }
    }

    private func otherSectionIDs(_ section: CleanSection) -> Set<URL> {
        Set(items.filter { $0.key != section }.flatMap { $0.value.map(\.url) })
    }

    private func measure(_ section: CleanSection, urls: [URL]) async {
        let width = max(4, ProcessInfo.processInfo.activeProcessorCount)
        await withTaskGroup(of: (URL, Int64).self) { group in
            var pending = urls[...]
            func startNext() {
                guard let url = pending.popFirst() else { return }
                group.addTask { (url, await Self.size(of: url)) }
            }
            for _ in 0..<width { startNext() }
            for await (url, size) in group {
                if let index = items[section]?.firstIndex(where: { $0.url == url }) {
                    items[section]?[index].size = size
                }
                startNext()
            }
        }
    }

    @concurrent
    nonisolated private static func size(of url: URL) async -> Int64 {
        DiskUsage.allocatedSize(of: url)
    }

    func refreshVolume() {
        volume = DiskUsage.volumeStatus()
    }

    // MARK: 选择

    func toggle(_ item: CleanItem) {
        if selection.contains(item.url) { selection.remove(item.url) } else { selection.insert(item.url) }
    }

    func selectAll(in section: CleanSection) {
        // "全选" 不会勾选需要谨慎的条目（如 Xcode Archives），需要手动勾选。
        for item in visibleItems(section) where !item.caution {
            selection.insert(item.url)
        }
    }

    func deselectAll(in section: CleanSection) {
        for item in items[section] ?? [] { selection.remove(item.url) }
    }

    // MARK: 清理

    func clean(_ section: CleanSection) async {
        let targets = selectedItems(in: section)
        guard !targets.isEmpty else { return }
        isCleaning = true
        let result = await Cleaner.clean(targets, moveToTrash: moveToTrash)
        let removed = Set(result.removed)
        items[section]?.removeAll { removed.contains($0.url) }
        selection.subtract(removed)
        lastResult = result
        isCleaning = false
        refreshVolume()
    }

    // MARK: 扫描目录

    func addRoot(_ url: URL) {
        guard !projectRoots.contains(url) else { return }
        projectRoots.append(url)
        scan(.projects)
    }

    func removeRoot(_ url: URL) {
        projectRoots.removeAll { $0 == url }
        scan(.projects)
    }
}
