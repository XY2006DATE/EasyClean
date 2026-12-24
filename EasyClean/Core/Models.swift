//
//  Models.swift
//  EasyClean
//

import Foundation

enum CleanSection: String, CaseIterable, Identifiable, Hashable {
    case projects
    case devCaches
    case appCaches

    var id: String { rawValue }

    var title: String {
        switch self {
        case .projects: "项目依赖"
        case .devCaches: "开发缓存"
        case .appCaches: "应用缓存"
        }
    }

    var symbol: String {
        switch self {
        case .projects: "shippingbox"
        case .devCaches: "hammer"
        case .appCaches: "square.stack.3d.up"
        }
    }

    var summary: String {
        switch self {
        case .projects: "node_modules、target、.build、Pods、.venv 等可以重新安装或编译出来的目录。"
        case .devCaches: "Xcode、npm、pip、Cargo、Gradle、Homebrew 等工具的全局缓存。"
        case .appCaches: "~/Library/Caches 下各个应用的缓存，应用会在需要时重新生成。"
        }
    }
}

nonisolated struct CleanItem: Identifiable, Hashable, Sendable {
    var id: URL { url }
    let url: URL
    let title: String
    /// 生态 / 分组，比如 "Node.js"、"Xcode"。
    let tag: String
    let detail: String
    var size: Int64? = nil
    var lastModified: Date? = nil
    var caution: Bool = false
}

nonisolated enum Format {
    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter
    }()

    static func bytes(_ value: Int64) -> String {
        byteFormatter.string(fromByteCount: value)
    }

    static func abbreviatedPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.path
        if path.hasPrefix(home) { return "~" + path.dropFirst(home.count) }
        return path
    }

    static func age(_ date: Date?) -> String? {
        guard let date else { return nil }
        let days = Int(Date().timeIntervalSince(date) / 86_400)
        switch days {
        case ..<1: return "今天"
        case 1..<30: return "\(days) 天前"
        case 30..<365: return "\(days / 30) 个月前"
        default: return "\(days / 365) 年前"
        }
    }
}
