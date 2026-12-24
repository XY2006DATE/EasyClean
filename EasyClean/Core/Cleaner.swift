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
            if item.inUse {
                result.failures.append((item.url, "正在使用中，请先关闭后再清理"))
                continue
            }
            if let message = perform(item, moveToTrash: moveToTrash, fm: fm) {
                result.failures.append((item.url, message))
            } else {
                result.removed.append(item.url)
                result.freed += item.size ?? 0
            }
        }
        return result
    }

    /// 执行删除，成功返回 nil，失败返回错误说明。
    private static func perform(_ item: CleanItem, moveToTrash: Bool, fm: FileManager) -> String? {
        switch item.action {
        case .remove:
            return removeWithRetry(item.url, moveToTrash: moveToTrash, fm: fm)
        case .androidAVD(let ini):
            if let error = removeWithRetry(item.url, moveToTrash: moveToTrash, fm: fm) { return error }
            return removeWithRetry(ini, moveToTrash: moveToTrash, fm: fm)
        case .simulator(let udid):
            Shell.run("/usr/bin/xcrun", ["simctl", "shutdown", udid])
            return tool(["simctl", "delete", udid])
        case .simulatorRuntime(let id):
            return tool(["simctl", "runtime", "delete", id])
        }
    }

    private static func tool(_ arguments: [String]) -> String? {
        guard let output = Shell.run("/usr/bin/xcrun", arguments) else { return "无法运行 xcrun，请确认已安装 Xcode" }
        guard output.status == 0 else { return output.stderr.isEmpty ? "xcrun 退出码 \(output.status)" : output.stderr }
        return nil
    }

    private static func removeWithRetry(_ url: URL, moveToTrash: Bool, fm: FileManager) -> String? {
        do {
            try remove(url, moveToTrash: moveToTrash, fm: fm)
            return nil
        } catch {
            // 只读目录（如 Go 模块缓存）先改权限再试一次。
            DiskUsage.makeWritable(url)
            do {
                try remove(url, moveToTrash: moveToTrash, fm: fm)
                return nil
            } catch {
                return error.localizedDescription
            }
        }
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
