//
//  Models.swift
//  EasyClean
//

import Foundation

enum CleanSection: String, CaseIterable, Identifiable, Hashable {
    case overview
    case projects
    case devCaches
    case devices
    case appCaches

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "空间分析"
        case .projects: "项目依赖"
        case .devCaches: "开发缓存"
        case .devices: "模拟器与 SDK"
        case .appCaches: "应用缓存"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "chart.pie"
        case .projects: "shippingbox"
        case .devCaches: "hammer"
        case .devices: "iphone.gen3"
        case .appCaches: "square.stack.3d.up"
        }
    }

    /// 可清理条目所在的分区（空间分析本身不是）。
    static var cleanable: [CleanSection] { allCases.filter { $0 != .overview } }

    var summary: String {
        switch self {
        case .overview: "整块磁盘的每一部分占用，加起来正好等于系统报告的已用空间。"
        case .projects: "node_modules、target、.build、Pods、.venv 等可以重新安装或编译出来的目录。"
        case .devCaches: "Xcode、npm、pip、Cargo、Gradle、Homebrew 等工具的全局缓存。"
        case .devices: "iOS 模拟器、模拟器运行时、设备调试符号、Android 模拟器与 SDK 组件，通常是最占空间的部分。"
        case .appCaches: "~/Library/Caches 下各个应用的缓存，应用会在需要时重新生成。"
        }
    }
}

/// 条目如何被删除。大多数是普通文件夹；模拟器和运行时必须交给 Xcode 工具删除，
/// 直接删目录会让 CoreSimulator 的状态错乱。
nonisolated enum CleanAction: Hashable, Sendable {
    case remove
    case simulator(udid: String)
    case simulatorRuntime(id: String)
    /// Android 模拟器：删除 .avd 目录的同时删除同名 .ini。
    case androidAVD(ini: URL)

    /// 是否可以移到废纸篓（Xcode 工具删除的条目不行）。
    var supportsTrash: Bool {
        switch self {
        case .remove, .androidAVD: true
        case .simulator, .simulatorRuntime: false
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
    var action: CleanAction = .remove
    /// 正在使用（如已启动的模拟器），不能清理。
    var inUse: Bool = false
    /// 用来显示图标的应用路径（应用缓存）。
    var iconPath: String? = nil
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
