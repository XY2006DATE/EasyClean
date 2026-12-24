//
//  DiskMap.swift
//  EasyClean
//
//  整块磁盘的占用分析：从 APFS 容器开始，一直拆到具体的文件夹，
//  保证所有部分加起来正好等于系统报告的已用空间。
//

import Darwin
import Foundation
import os

/// 磁盘地图中的一个节点（文件夹，或者是合并后的"其他"）。
nonisolated struct DiskNode: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case folder
        /// 这个文件夹里直接存放的文件（不在子文件夹里）。
        case looseFiles
        /// 太小而合并的若干子项。
        case others(count: Int)
        /// 没有对应文件夹的部分：系统卷、虚拟内存、无法读取的空间等。
        case virtual
    }

    var id: String
    var name: String
    /// 用户看到的路径（Data 卷前缀已去掉）。虚拟节点为空。
    var path: String
    var size: Int64
    var kind: Kind = .folder
    var note: String? = nil
    var children: [DiskNode]? = nil
    /// 遍历时遇到无法读取的子目录数（权限不足）。
    var unreadable: Int = 0
}

/// APFS 容器概况。
nonisolated struct ContainerInfo: Sendable {
    struct Volume: Sendable {
        let name: String
        let role: String
        let used: Int64
    }
    let capacity: Int64
    let free: Int64
    let volumes: [Volume]

    var used: Int64 { capacity - free }
}

nonisolated final class ScanProgress: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: Int64(0))
    func add(_ bytes: Int64) { lock.withLock { $0 += bytes } }
    var bytes: Int64 { lock.withLock { $0 } }
}

nonisolated enum DiskMap {
    static let dataRoot = "/System/Volumes/Data"
    /// 小于这个大小的子项会合并成"其他"，避免列表过长。
    static let pruneThreshold: Int64 = 200 * 1024 * 1024
    static let maxChildren = 40
    /// 记录到 Data 卷根以下第几层。再深的内容计入最深一层的文件夹。
    static let maxDepth = 9

    // MARK: 容器

    static func containerInfo() -> ContainerInfo? {
        // 找到 Data 卷所在的 APFS 容器。
        guard let info = Shell.run("/usr/sbin/diskutil", ["info", "-plist", dataRoot]),
              let plist = try? PropertyListSerialization.propertyList(from: info.stdout, format: nil) as? [String: Any],
              let container = plist["APFSContainerReference"] as? String,
              let list = Shell.run("/usr/sbin/diskutil", ["apfs", "list", "-plist", container]),
              let root = try? PropertyListSerialization.propertyList(from: list.stdout, format: nil) as? [String: Any],
              let containers = root["Containers"] as? [[String: Any]],
              let entry = containers.first
        else { return nil }

        let capacity = (entry["CapacityCeiling"] as? NSNumber)?.int64Value ?? 0
        let free = (entry["CapacityFree"] as? NSNumber)?.int64Value ?? 0
        let volumes = (entry["Volumes"] as? [[String: Any]] ?? []).map { volume in
            ContainerInfo.Volume(
                name: volume["Name"] as? String ?? "",
                role: (volume["Roles"] as? [String])?.first ?? "",
                used: (volume["CapacityInUse"] as? NSNumber)?.int64Value ?? 0
            )
        }
        return ContainerInfo(capacity: capacity, free: free, volumes: volumes)
    }

    // MARK: 完整分析

    /// 生成整块磁盘的占用树。根节点的大小等于容器已用空间。
    @concurrent
    static func analyze(progress: ScanProgress) async -> (root: DiskNode, container: ContainerInfo?) {
        let container = containerInfo()
        async let dataTree = scan(path: dataRoot, depth: 0, progress: progress)
        var data = await dataTree
        data.name = "数据"
        data.note = "你的文件、应用和它们的数据（Macintosh HD - Data 卷）"

        guard let container else {
            return (data, nil)
        }

        var top: [DiskNode] = []
        let dataVolume = container.volumes.first { $0.role == "Data" }

        // Data 卷：实际统计到的 + 统计不到的部分。
        if let dataVolume {
            let missing = dataVolume.used - data.size
            if missing > 0 {
                var children = data.children ?? []
                children.append(DiskNode(
                    id: "virtual:data-hidden", name: "无法统计的部分", path: "", size: missing, kind: .virtual,
                    note: "受系统保护或需要“完全磁盘访问权限”才能读取的文件、APFS 快照与元数据"
                ))
                data.children = children.sorted { $0.size > $1.size }
            }
            data.size = max(data.size, dataVolume.used)
        }
        top.append(data)

        // 其他卷：系统、预启动、恢复、虚拟内存等。
        let systemVolumes = container.volumes.filter { $0.role != "Data" }
        if !systemVolumes.isEmpty {
            let children = systemVolumes.map { volume in
                DiskNode(id: "volume:\(volume.name)", name: volumeTitle(volume), path: "", size: volume.used,
                         kind: .virtual, note: volumeNote(volume.role))
            }.sorted { $0.size > $1.size }
            top.append(DiskNode(
                id: "virtual:system", name: "macOS 系统", path: "",
                size: children.reduce(0) { $0 + $1.size }, kind: .virtual,
                note: "系统卷、启动与恢复分区、虚拟内存，由 macOS 管理，不能清理", children: children
            ))
        }

        let used = container.used
        let accounted = top.reduce(0) { $0 + $1.size }
        // APFS 容器层面的开销（卷之间共享的元数据等）。
        if used - accounted > 64 * 1024 * 1024 {
            top.append(DiskNode(id: "virtual:apfs", name: "APFS 容器开销", path: "", size: used - accounted,
                                kind: .virtual, note: "文件系统自身的元数据与保留空间"))
        }
        let root = DiskNode(id: "root", name: "已用空间", path: "", size: used, kind: .virtual,
                            children: top.sorted { $0.size > $1.size })
        return (root, container)
    }

    private static func volumeTitle(_ volume: ContainerInfo.Volume) -> String {
        switch volume.role {
        case "System": "系统卷"
        case "Preboot": "预启动卷"
        case "Recovery": "恢复卷"
        case "VM": "虚拟内存（交换文件）"
        case "Update": "系统更新"
        default: volume.name
        }
    }

    private static func volumeNote(_ role: String) -> String? {
        switch role {
        case "System": "只读的 macOS 系统本身"
        case "Preboot": "启动所需文件与系统更新的加密信息"
        case "Recovery": "macOS 恢复模式"
        case "VM": "内存不足时使用的交换文件，重启后会变小"
        default: nil
        }
    }

    // MARK: 遍历

    /// 浅层目录拆开并行统计，深层目录整棵子树用 fts 一次遍历。
    private static func scan(path: String, depth: Int, progress: ScanProgress) async -> DiskNode {
        if depth >= splitDepth(for: path) {
            return walk(path: path, depth: depth, progress: progress)
        }

        let fm = FileManager.default
        let children = (try? fm.contentsOfDirectory(atPath: path)) ?? []
        var looseBytes: Int64 = 0
        var directories: [String] = []
        var rootStat = stat()
        let device = lstat(path, &rootStat) == 0 ? rootStat.st_dev : 0
        if device != 0 { looseBytes += Int64(rootStat.st_blocks) * 512 }

        for name in children {
            let child = (path as NSString).appendingPathComponent(name)
            var st = stat()
            guard lstat(child, &st) == 0 else { continue }
            // 不跨越挂载点（如 DeviceFS、模拟器镜像、外接磁盘）。
            if st.st_dev != device { continue }
            if (st.st_mode & S_IFMT) == S_IFDIR {
                directories.append(child)
            } else {
                looseBytes += Int64(st.st_blocks) * 512
            }
        }
        progress.add(looseBytes)

        let nodes = await withTaskGroup(of: DiskNode.self) { group in
            for dir in directories {
                group.addTask { await scan(path: dir, depth: depth + 1, progress: progress) }
            }
            var result: [DiskNode] = []
            for await node in group { result.append(node) }
            return result
        }

        var node = DiskNode(id: path, name: (path as NSString).lastPathComponent, path: displayPath(path), size: 0)
        node.unreadable = (try? fm.contentsOfDirectory(atPath: path)) == nil ? 1 : 0
        node.size = nodes.reduce(looseBytes) { $0 + $1.size }
        node.children = finalize(children: nodes, looseFiles: looseBytes, parentID: path)
        return node
    }

    /// 主目录、资源库这类很大的目录多拆几层，充分并行。
    private static func splitDepth(for path: String) -> Int {
        let relative = path.dropFirst(dataRoot.count).split(separator: "/")
        if relative.first == "Users" {
            if relative.count >= 3, relative[2] == "Library" { return 5 }
            return 4
        }
        return 2
    }

    /// 单线程 fts 遍历一棵子树，按需建立节点（深度受 maxDepth 限制）。
    private static func walk(path: String, depth baseDepth: Int, progress: ScanProgress) -> DiskNode {
        final class Builder {
            let path: String
            var size: Int64 = 0
            var looseFiles: Int64 = 0
            var children: [DiskNode] = []
            var unreadable = 0
            init(path: String) { self.path = path }
        }

        var stack: [Builder] = []
        var result: DiskNode?
        var seenLinks = Set<UInt64>()
        var pending: Int64 = 0

        DiskUsage.walk(path, options: FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV) { entry in
            let info = Int32(entry.pointee.fts_info)
            let level = Int(entry.pointee.fts_level)
            let depth = baseDepth + level
            let st = entry.pointee.fts_statp?.pointee

            switch info {
            case FTS_D:
                let blocks = Int64(st?.st_blocks ?? 0) * 512
                if depth <= maxDepth || stack.isEmpty {
                    let builder = Builder(path: String(cString: entry.pointee.fts_path))
                    builder.size = blocks
                    builder.looseFiles = blocks
                    stack.append(builder)
                } else {
                    stack.last?.size += blocks
                }
                pending += blocks

            case FTS_DP, FTS_DNR, FTS_ERR:
                // 读不了的目录：fts 先以 FTS_D 返回它，再以 FTS_DNR 返回一次，而且不会再有 FTS_DP，
                // 所以这里也要把它当作结束来出栈，否则整棵子树都会丢失。
                let currentPath = String(cString: entry.pointee.fts_path)
                guard let builder = stack.last, builder.path == currentPath else {
                    if info != FTS_DP { stack.last?.unreadable += 1 }
                    break
                }
                if info != FTS_DP { builder.unreadable += 1 }
                stack.removeLast()
                var node = DiskNode(id: builder.path, name: (builder.path as NSString).lastPathComponent,
                                    path: displayPath(builder.path), size: builder.size)
                node.unreadable = builder.unreadable
                node.children = finalize(children: builder.children, looseFiles: builder.looseFiles, parentID: builder.path)
                if let parent = stack.last {
                    parent.size += node.size
                    parent.unreadable += node.unreadable
                    // 已超过深度限制的层级的文件，在父节点眼中属于"子文件夹"内容，而不是直接存放的文件。
                    parent.children.append(node)
                } else {
                    result = node
                }

            case FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT:
                guard let st else { break }
                if info == FTS_F, st.st_nlink > 1 {
                    // 硬链接只计一次（同一 Data 卷内 inode 唯一）。
                    if !seenLinks.insert(UInt64(st.st_ino)).inserted { break }
                }
                let blocks = Int64(st.st_blocks) * 512
                if let top = stack.last {
                    top.size += blocks
                    // 只有深度没超限时，这个文件才是 top 直接包含的文件。
                    if depth - 1 <= maxDepth { top.looseFiles += blocks }
                }
                pending += blocks

            default:
                break
            }

            if pending > 256 * 1024 * 1024 {
                progress.add(pending)
                pending = 0
            }
            return .next
        }
        progress.add(pending)
        return result ?? DiskNode(id: path, name: (path as NSString).lastPathComponent, path: displayPath(path), size: 0, unreadable: 1)
    }

    /// 排序、合并小项，并在需要时加入"此文件夹中的文件"。
    private static func finalize(children: [DiskNode], looseFiles: Int64, parentID: String) -> [DiskNode]? {
        var list = children.sorted { $0.size > $1.size }
        if looseFiles >= pruneThreshold, !list.isEmpty {
            list.append(DiskNode(id: parentID + "/:files", name: "此文件夹中的文件", path: displayPath(parentID),
                                 size: looseFiles, kind: .looseFiles))
            list.sort { $0.size > $1.size }
        }
        var kept: [DiskNode] = []
        var otherSize: Int64 = 0
        var otherCount = 0
        for (index, child) in list.enumerated() {
            if child.size >= pruneThreshold && index < maxChildren {
                kept.append(child)
            } else {
                otherSize += child.size
                otherCount += 1
            }
        }
        // 只剩"其他"时不再展开，这个文件夹本身就是叶子。
        if kept.isEmpty { return nil }
        if otherSize > 0 {
            let fileOnly = otherCount == 1 && list.contains { $0.kind == .looseFiles && $0.size < pruneThreshold }
            kept.append(DiskNode(id: parentID + "/:others", name: fileOnly ? "其他文件" : "其他 \(otherCount) 项",
                                 path: displayPath(parentID), size: otherSize, kind: .others(count: otherCount)))
        }
        return kept
    }

    static func displayPath(_ path: String) -> String {
        guard path.hasPrefix(dataRoot) else { return path }
        let trimmed = String(path.dropFirst(dataRoot.count))
        return trimmed.isEmpty ? "/" : trimmed
    }
}
