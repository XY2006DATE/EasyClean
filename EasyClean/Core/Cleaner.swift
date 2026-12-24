//
//  Cleaner.swift
//  EasyClean
//

import AppKit
import Foundation

nonisolated enum NSWorkspaceBridge {
    static func urlForApplication(bundleIdentifier: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }
}

nonisolated struct CleanResult: Sendable {
    var removed: [URL] = []
    var freed: Int64 = 0
    var failures: [(url: URL, message: String)] = []
}

nonisolated enum Cleaner {
    /// 删除（或移到废纸篓）给定的条目。返回成功与失败的结果。
    @concurrent
    static func clean(_ items: [CleanItem], moveToTrash: Bool) async -> CleanResult {
        let fm = FileManager.default
        var result = CleanResult()

        for item in items {
            if Task.isCancelled { break }
            do {
                try remove(item.url, moveToTrash: moveToTrash, fm: fm)
                result.removed.append(item.url)
                result.freed += item.size ?? 0
            } catch {
                // 只读目录（如 Go 模块缓存）先改权限再试一次。
                DiskUsage.makeWritable(item.url)
                do {
                    try remove(item.url, moveToTrash: moveToTrash, fm: fm)
                    result.removed.append(item.url)
                    result.freed += item.size ?? 0
                } catch {
                    result.failures.append((item.url, error.localizedDescription))
                }
            }
        }
        return result
    }

    private static func remove(_ url: URL, moveToTrash: Bool, fm: FileManager) throws {
        guard fm.fileExists(atPath: url.path) else { return }
        if moveToTrash {
            try fm.trashItem(at: url, resultingItemURL: nil)
        } else {
            try fm.removeItem(at: url)
        }
    }
}
