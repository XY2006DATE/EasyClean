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

// MARK: - 品牌

extension Color {
    /// 和应用图标底色一致的蓝色。
    static let brand = Color(red: 0.04, green: 0.52, blue: 1.0)
}

/// 应用图标里的扫帚（几何与 scripts/make_icon.swift 完全相同），可以像 SF Symbol 一样缩放和着色。
struct BroomShape: Shape {
    private static let unitPath: CGPath = {
        // 与图标脚本相同的坐标（y 轴向上）。
        let parts = CGMutablePath()
        parts.addPath(CGPath(roundedRect: CGRect(x: -30, y: 40, width: 60, height: 330),
                             cornerWidth: 30, cornerHeight: 30, transform: nil))
        parts.addPath(CGPath(roundedRect: CGRect(x: -95, y: -20, width: 190, height: 70),
                             cornerWidth: 22, cornerHeight: 22, transform: nil))
        let bristles = CGMutablePath()
        bristles.move(to: CGPoint(x: -105, y: -40))
        bristles.addLine(to: CGPoint(x: 105, y: -40))
        bristles.addLine(to: CGPoint(x: 185, y: -330))
        bristles.addQuadCurve(to: CGPoint(x: -185, y: -330), control: CGPoint(x: 0, y: -365))
        bristles.closeSubpath()

        let slits = CGMutablePath()
        for x in [-62.0, 0.0, 62.0] {
            slits.move(to: CGPoint(x: x * 0.55, y: -150))
            slits.addLine(to: CGPoint(x: x * 1.35, y: -380))
        }
        let slitArea = slits.copy(strokingWithWidth: 22, lineCap: .round, lineJoin: .round, miterLimit: 10)

        let broom = parts.union(bristles).subtracting(slitArea)
        // 和图标一样倾斜，再把 y 轴翻转成 SwiftUI 的方向。
        var transform = CGAffineTransform(scaleX: 1, y: -1).rotated(by: -.pi / 5.5)
        return broom.copy(using: &transform) ?? broom
    }()

    func path(in rect: CGRect) -> Path {
        let path = Self.unitPath
        let bounds = path.boundingBoxOfPath
        let scale = min(rect.width / bounds.width, rect.height / bounds.height)
        var transform = CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -bounds.midX, y: -bounds.midY)
        return Path(path.copy(using: &transform) ?? path)
    }
}

/// 行内使用的扫帚标记（替代 sparkles）。
struct BroomGlyph: View {
    var size: CGFloat = 12

    var body: some View {
        BroomShape()
            .frame(width: size, height: size)
    }
}

/// 应用图标：蓝色圆角方块 + 白色扫帚，和 scripts/make_icon.swift 画的一致。
/// 直接绘制而不是读取系统里的应用图标，避免图标缓存没刷新时显示成占位图。
struct AppIconImage: View {
    var size: CGFloat = 32

    var body: some View {
        // 图标脚本里方块占画布的 824/1024，扫帚约占方块的 60%。
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(Color.brand)
            .overlay {
                BroomShape()
                    .fill(.white)
                    .padding(size * 0.2)
            }
            .frame(width: size, height: size)
    }
}
