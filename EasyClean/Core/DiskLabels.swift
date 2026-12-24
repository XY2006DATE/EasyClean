//
//  DiskLabels.swift
//  EasyClean
//
//  把磁盘地图里的路径翻译成看得懂的名字和说明。
//

import Foundation

nonisolated enum DiskLabels {
    private static let home = FileManager.default.homeDirectoryForCurrentUser.path

    struct Label {
        var title: String
        var note: String?
        var symbol: String
    }

    static func label(for node: DiskNode) -> Label {
        switch node.kind {
        case .looseFiles: return Label(title: node.name, note: "直接放在这个文件夹里的文件", symbol: "doc.on.doc")
        case .others: return Label(title: node.name, note: "每项都小于 200 MB", symbol: "ellipsis.circle")
        case .virtual: return Label(title: node.name, note: node.note, symbol: virtualSymbol(node.id))
        case .folder: break
        }

        let path = node.path
        if let known = known[path] { return known }
        let relativeHome = path.hasPrefix(home + "/") ? String(path.dropFirst(home.count)) : nil
        if let relativeHome, let known = homeKnown[relativeHome] { return known }
        if path == home { return Label(title: "你的主目录", note: path, symbol: "house") }

        let name = node.name
        if name.hasPrefix("com_apple_MobileAsset_") {
            let asset = String(name.dropFirst("com_apple_MobileAsset_".count))
            return Label(title: assetTitle(asset), note: "macOS 下载的系统资源", symbol: "shippingbox")
        }
        if name.hasSuffix(".app") {
            return Label(title: String(name.dropLast(4)), note: nil, symbol: "app")
        }
        return Label(title: name, note: nil, symbol: name.hasPrefix(".") ? "folder.badge.gearshape" : "folder")
    }

    private static func virtualSymbol(_ id: String) -> String {
        switch id {
        case "virtual:data-hidden": "lock"
        case "virtual:system": "applelogo"
        case "virtual:apfs": "internaldrive"
        default: id.hasPrefix("volume:") ? "internaldrive" : "square.dashed"
        }
    }

    private static func assetTitle(_ asset: String) -> String {
        switch asset {
        case "iOSSimulatorRuntime": "iOS 模拟器运行时"
        case "watchOSSimulatorRuntime": "watchOS 模拟器运行时"
        case "xrOSSimulatorRuntime": "visionOS 模拟器运行时"
        case "tvOSSimulatorRuntime": "tvOS 模拟器运行时"
        case "AppleDeveloperDocumentation": "Xcode 开发文档"
        case "MetalToolchain": "Metal 工具链"
        default: asset.replacingOccurrences(of: "_", with: " ")
        }
    }

    private static let known: [String: Label] = [
        "/Users": Label(title: "用户", note: "所有用户的主目录与共享文件夹", symbol: "person.2"),
        "/Users/Shared": Label(title: "共享文件夹", note: "所有用户都能访问，游戏平台常把游戏装在这里", symbol: "folder.badge.person.crop"),
        "/System": Label(title: "系统资源", note: "macOS 按需下载的资源，如模拟器运行时、开发文档、语言模型", symbol: "gearshape.2"),
        "/System/Library/AssetsV2": Label(title: "系统下载的资源", note: "模拟器运行时可在“模拟器与 SDK”中清理", symbol: "arrow.down.circle"),
        "/Applications": Label(title: "应用程序", note: "安装的 App", symbol: "square.grid.2x2"),
        "/private": Label(title: "系统数据", note: "临时文件、系统缓存、日志与诊断数据", symbol: "cpu"),
        "/private/tmp": Label(title: "临时文件", note: "重启后通常会被清空", symbol: "clock.arrow.circlepath"),
        "/private/var/folders": Label(title: "临时与缓存文件", note: "各个应用的临时目录，系统会自动清理", symbol: "clock.arrow.circlepath"),
        "/private/var/vm": Label(title: "睡眠镜像", note: "合盖睡眠时保存内存内容", symbol: "moon"),
        "/private/var/db": Label(title: "系统数据库", note: "诊断、日志索引等", symbol: "cylinder"),
        "/Library": Label(title: "全局资源库", note: "所有用户共享的应用数据与开发工具", symbol: "books.vertical"),
        "/Library/Developer": Label(title: "全局开发工具", note: "命令行工具、模拟器配置", symbol: "hammer"),
        "/opt": Label(title: "/opt", note: nil, symbol: "terminal"),
        "/opt/homebrew": Label(title: "Homebrew", note: "brew 安装的命令行工具与库", symbol: "mug"),
        "/usr": Label(title: "/usr", note: nil, symbol: "terminal"),
        "/usr/local": Label(title: "本地安装的工具", note: "手动安装或 Intel 版 Homebrew 的工具", symbol: "terminal"),
    ]

    private static let homeKnown: [String: Label] = [
        "/Desktop": Label(title: "桌面", note: nil, symbol: "menubar.dock.rectangle"),
        "/Documents": Label(title: "文稿", note: nil, symbol: "doc"),
        "/Downloads": Label(title: "下载", note: nil, symbol: "arrow.down.circle"),
        "/Pictures": Label(title: "图片", note: nil, symbol: "photo"),
        "/Movies": Label(title: "影片", note: nil, symbol: "film"),
        "/Music": Label(title: "音乐", note: nil, symbol: "music.note"),
        "/.Trash": Label(title: "废纸篓", note: "清空废纸篓即可释放", symbol: "trash"),
        "/Library": Label(title: "资源库", note: "应用数据、缓存、开发者数据", symbol: "books.vertical"),
        "/Library/Developer": Label(title: "开发者数据", note: "Xcode、模拟器、调试符号", symbol: "hammer"),
        "/Library/Developer/CoreSimulator": Label(title: "iOS 模拟器", note: "可在“模拟器与 SDK”中逐个清理", symbol: "iphone.gen3"),
        "/Library/Developer/Xcode": Label(title: "Xcode 数据", note: "DerivedData、调试符号、归档", symbol: "hammer"),
        "/Library/Application Support": Label(title: "应用数据", note: "各个应用保存的数据，删除前请确认", symbol: "folder.badge.gearshape"),
        "/Library/Containers": Label(title: "沙盒应用数据", note: "微信、QQ 等 App Store 应用的数据", symbol: "shippingbox"),
        "/Library/Group Containers": Label(title: "应用组共享数据", note: nil, symbol: "shippingbox"),
        "/Library/Caches": Label(title: "缓存", note: "可在“应用缓存”中清理", symbol: "square.stack.3d.up"),
        "/Library/Logs": Label(title: "日志", note: nil, symbol: "doc.text"),
        "/Library/Android": Label(title: "Android SDK", note: nil, symbol: "iphone.gen3"),
        "/Library/Mobile Documents": Label(title: "iCloud 云盘", note: "已下载到本地的 iCloud 文件", symbol: "icloud"),
        "/Library/Mail": Label(title: "邮件", note: nil, symbol: "envelope"),
        "/Library/Messages": Label(title: "信息", note: nil, symbol: "message"),
        "/.android": Label(title: ".android", note: "Android 模拟器（AVD）", symbol: "iphone.gen3"),
    ]
}
