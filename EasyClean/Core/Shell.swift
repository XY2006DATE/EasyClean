//
//  Shell.swift
//  EasyClean
//

import Foundation

nonisolated enum Shell {
    struct Output {
        let status: Int32
        let stdout: Data
        let stderr: String
    }

    /// 同步运行一个命令行工具。只在后台线程调用。
    @discardableResult
    static func run(_ executable: String, _ arguments: [String]) -> Output? {
        guard FileManager.default.isExecutableFile(atPath: executable) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        // 先读完输出再等待退出，避免输出太多时管道写满导致死锁。
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Output(status: process.terminationStatus, stdout: data,
                      stderr: String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 是否装了 Xcode / 命令行工具。没装时调用 /usr/bin/git 等会弹出安装提示，所以先检查。
    static let hasDeveloperTools: Bool = {
        guard let output = run("/usr/bin/xcode-select", ["-p"]), output.status == 0 else { return false }
        let path = String(decoding: output.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return FileManager.default.fileExists(atPath: path)
    }()

    static func json(_ executable: String, _ arguments: [String]) -> Any? {
        guard let output = run(executable, arguments), output.status == 0 else { return nil }
        return try? JSONSerialization.jsonObject(with: output.stdout)
    }
}
