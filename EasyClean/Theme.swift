//
//  Theme.swift
//  EasyClean
//
//  条目的分组方式、图标和颜色。
//

import AppKit
import SwiftUI

enum ItemStyle {
    /// 列表里按什么分组。
    static func group(for item: CleanItem, in section: CleanSection) -> String {
        switch section {
        case .projects:
            return String(item.tag.split(separator: " · ").first ?? Substring(item.tag))
        case .devices:
            if case .simulator = item.action { return "iOS 模拟器" }
            if item.tag.hasSuffix("调试符号") { return "真机调试符号" }
            return item.tag
        case .appCaches:
            return "应用缓存"
        case .devCaches, .overview:
            return item.tag
        }
    }

    struct Symbol {
        let name: String
        let color: Color
    }

    static func symbol(forGroup group: String) -> Symbol {
        switch group {
        case "Node.js", "Next.js", "Nuxt", "SvelteKit", "Turborepo", "Parcel", "Angular", "JavaScript":
            Symbol(name: "curlybraces", color: .green)
        case "Rust": Symbol(name: "gearshape.2.fill", color: .orange)
        case "Swift", "CocoaPods", "Carthage": Symbol(name: "swift", color: .orange)
        case "Xcode": Symbol(name: "hammer.fill", color: .blue)
        case "Maven", "Gradle", "JVM": Symbol(name: "cup.and.saucer.fill", color: .red)
        case "Flutter": Symbol(name: "bird.fill", color: .cyan)
        case "Python": Symbol(name: "chevron.left.forwardslash.chevron.right", color: .indigo)
        case "Go": Symbol(name: "hare.fill", color: .teal)
        case "Android", "Android 模拟器", "Android 系统镜像", "Android NDK":
            Symbol(name: group == "Android 模拟器" ? "iphone.gen3" : "shippingbox.fill", color: .green)
        case "iOS 模拟器": Symbol(name: "iphone", color: .blue)
        case "模拟器运行时": Symbol(name: "cpu.fill", color: .indigo)
        case "真机调试符号": Symbol(name: "ladybug.fill", color: .pink)
        case "编辑器": Symbol(name: "pencil.and.scribble", color: .purple)
        case "工具": Symbol(name: "wrench.and.screwdriver.fill", color: .gray)
        case "系统": Symbol(name: "doc.text.fill", color: .gray)
        case "应用缓存": Symbol(name: "square.stack.3d.up.fill", color: .blue)
        default: Symbol(name: "cube.fill", color: .purple)
        }
    }

    /// 应用缓存显示对应应用的图标，其他条目显示带颜色的符号。
    @MainActor
    static func appIcon(for item: CleanItem) -> NSImage? {
        guard let path = item.iconPath else { return nil }
        return NSWorkspace.shared.icon(forFile: path)
    }
}

/// 带颜色底板的 SF Symbol 图标。
struct SymbolBadge: View {
    let symbol: ItemStyle.Symbol
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: symbol.name)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(symbol.color.gradient, in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
    }
}

/// 小号的占比条。
struct ShareBar: View {
    let fraction: Double
    var color: Color = .accentColor

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(color.gradient).frame(width: max(3, proxy.size.width * min(1, fraction)))
            }
        }
    }
}

/// 卡片背景。
struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }
}
