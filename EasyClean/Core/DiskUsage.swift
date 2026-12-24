//
//  DiskUsage.swift
//  EasyClean
//
//  用 fts(3) 计算目录真实占用的磁盘空间，比 FileManager 枚举快得多。
//

import Darwin
import Foundation

nonisolated enum DiskUsage {
    private struct Inode: Hashable {
        let device: Int32
        let inode: UInt64
    }

    /// 目录（或文件）实际占用的磁盘块大小。硬链接只计一次（pnpm 等会大量使用硬链接）。
    static func allocatedSize(of url: URL) -> Int64 {
        var total: Int64 = 0
        var seenLinks = Set<Inode>()
        var visited = 0

        walk(url.path, options: FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV) { entry in
            visited += 1
            if visited & 0x3FF == 0, Task.isCancelled { return .stop }

            let info = Int32(entry.pointee.fts_info)
            guard let st = entry.pointee.fts_statp?.pointee else { return .next }
            switch info {
            case FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT:
                if info == FTS_F, st.st_nlink > 1 {
                    let key = Inode(device: st.st_dev, inode: st.st_ino)
                    if !seenLinks.insert(key).inserted { return .next }
                }
                total += Int64(st.st_blocks) * 512
            case FTS_D:
                total += Int64(st.st_blocks) * 512
            default:
                break
            }
            return .next
        }
        return total
    }

    /// 让目录下所有内容可写（例如 Go 模块缓存默认是只读的，直接删除会失败）。
    static func makeWritable(_ url: URL) {
        walk(url.path, options: FTS_PHYSICAL | FTS_NOCHDIR) { entry in
            let info = Int32(entry.pointee.fts_info)
            if info == FTS_D || info == FTS_F, let path = entry.pointee.fts_path {
                let mode = entry.pointee.fts_statp?.pointee.st_mode ?? 0
                chmod(path, mode | S_IWUSR | S_IRUSR | (info == FTS_D ? S_IXUSR : 0))
            }
            return .next
        }
    }

    /// 可用空间（考虑可清除空间）。
    static func volumeStatus() -> (available: Int64, total: Int64)? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let values = try? home.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey,
        ]),
            let available = values.volumeAvailableCapacityForImportantUsage,
            let total = values.volumeTotalCapacity
        else { return nil }
        return (available, Int64(total))
    }

    // MARK: - fts 遍历

    enum Step { case next, skip, stop }

    /// 遍历一棵目录树。回调返回 `.skip` 表示不进入该目录，`.stop` 表示终止遍历。
    static func walk(_ path: String, options: Int32, _ body: (UnsafeMutablePointer<FTSENT>) -> Step) {
        guard let cPath = strdup(path) else { return }
        defer { free(cPath) }
        var paths: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let fts = fts_open(&paths, options, nil) else { return }
        defer { fts_close(fts) }

        while let entry = fts_read(fts) {
            switch body(entry) {
            case .next: continue
            case .skip: fts_set(fts, entry, FTS_SKIP)
            case .stop: return
            }
        }
    }
}
