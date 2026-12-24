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
    var currentSection: CleanSection? = .overview

    // 空间分析
    var diskTree: DiskNode?
    var container: ContainerInfo?
    var isAnalyzing = false
    var analyzedBytes: Int64 = 0
    @ObservationIgnored private var analysisTask: Task<Void, Never>?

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
        static let rootsVersion = "projectRootsVersion"
    }

    /// 默认扫描目录规则的版本。旧版只扫描桌面和文稿，会漏掉 ~/AndroidStudioProjects、~/dify 这类项目。
    private static let currentRootsVersion = 2

    init() {
        let defaults = UserDefaults.standard
        if let saved = defaults.stringArray(forKey: Keys.roots),
           defaults.integer(forKey: Keys.rootsVersion) >= Self.currentRootsVersion {
            projectRoots = saved.map { URL(fileURLWithPath: $0, isDirectory: true) }
        } else {
            projectRoots = Self.defaultRoots()
            defaults.set(projectRoots.map(\.path), forKey: Keys.roots)
            defaults.set(Self.currentRootsVersion, forKey: Keys.rootsVersion)
        }
        if defaults.object(forKey: Keys.trash) != nil { moveToTrash = defaults.bool(forKey: Keys.trash) }
        minimumAgeDays = defaults.integer(forKey: Keys.minAge)
        refreshVolume()
    }

    /// 默认扫描整个主目录（跳过 Library、图片、音乐等），项目放在哪里都能找到。
    static func defaultRoots() -> [URL] {
        [FileManager.default.homeDirectoryForCurrentUser]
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
        CleanSection.cleanable.forEach(scan)
        analyzeDisk()
    }

    func analyzeDisk() {
        analysisTask?.cancel()
        isAnalyzing = true
        analyzedBytes = 0
        let progress = ScanProgress()
        analysisTask = Task {
            let poller = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(250))
                    analyzedBytes = progress.bytes
                }
            }
            let (tree, info) = await DiskMap.analyze(progress: progress)
            poller.cancel()
            guard !Task.isCancelled else { return }
            diskTree = tree
            container = info
            isAnalyzing = false
        }
    }

    /// EasyClean 能清理的内容中，位于某个路径之下的总大小（用于空间分析里的"可清理"标记）。
    func cleanableSize(under path: String) -> (size: Int64, section: CleanSection?) {
        guard !path.isEmpty, path != "/" else { return (0, nil) }
        var total: Int64 = 0
        var bySection: [CleanSection: Int64] = [:]
        for section in CleanSection.cleanable {
            for item in items[section] ?? [] {
                let itemPath = item.url.path
                if itemPath == path || itemPath.hasPrefix(path + "/") {
                    total += item.size ?? 0
                    bySection[section, default: 0] += item.size ?? 0
                }
            }
        }
        return (total, bySection.max { $0.value < $1.value }?.key)
    }

    /// 系统可自动清除的空间 = "重要用途可用空间" − 真正未分配的空间。
    var purgeable: Int64? {
        guard let container, let volume else { return nil }
        return volume.available - container.free
    }

    var totalCleanable: Int64 {
        CleanSection.cleanable.reduce(0) { $0 + total($1) }
    }

    func scan(_ section: CleanSection) {
        if section == .overview { analyzeDisk(); return }
        scanTasks[section]?.cancel()
        scanning.insert(section)
        let roots = projectRoots

        scanTasks[section] = Task {
            let previous = Set((items[section] ?? []).map(\.url))
            if section == .projects {
                // 项目扫描最慢：边找边显示、边算大小。
                items[section] = []
                for await batch in Scanner.projectArtifacts(in: roots) {
                    guard !Task.isCancelled else { return }
                    let existing = Set((items[section] ?? []).map(\.url))
                    let fresh = batch.filter { !existing.contains($0.url) }
                    items[section, default: []] += fresh
                    await measure(section, urls: fresh.map(\.url))
                }
            } else {
                let found: [CleanItem]
                switch section {
                case .projects, .overview: found = []
                case .devCaches: found = await Scanner.findDevCaches()
                case .devices: found = await DeviceScanner.findAll()
                case .appCaches: found = await Scanner.findAppCaches()
                }
                guard !Task.isCancelled else { return }
                items[section] = found
                await measure(section, urls: found.filter { $0.size == nil }.map(\.url))
            }
            guard !Task.isCancelled else { return }

            // 去掉已经消失的条目的勾选；空目录没什么可清理的，也去掉。
            let current = Set((items[section] ?? []).map(\.url))
            selection.subtract(previous.subtracting(current))
            items[section]?.removeAll { ($0.size ?? 0) < 4096 }
            scanning.remove(section)
            refreshVolume()
        }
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
        if container != nil {
            Task {
                let info = await Self.loadContainer()
                if let info { container = info }
            }
        }
    }

    @concurrent
    nonisolated private static func loadContainer() async -> ContainerInfo? {
        DiskMap.containerInfo()
    }

    // MARK: 选择

    func toggle(_ item: CleanItem) {
        guard !item.inUse else { return }
        if selection.contains(item.url) { selection.remove(item.url) } else { selection.insert(item.url) }
    }

    func selectAll(in section: CleanSection) {
        // "全选" 不会勾选需要谨慎的条目（如 Xcode Archives），需要手动勾选。
        for item in visibleItems(section) where !item.caution && !item.inUse {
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
