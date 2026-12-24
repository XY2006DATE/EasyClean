//
//  OverviewView.swift
//  EasyClean
//
//  空间分析：整块磁盘的占用构成。
//

import AppKit
import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    /// 当前进入的文件夹路径（节点 id），空表示顶层。重新分析后按 id 重新定位。
    @State private var trail: [String] = []

    var body: some View {
        VStack(spacing: 0) {
            if let tree = model.diskTree, let container = model.container {
                let nodes = Self.resolve(trail, in: tree)
                let current = nodes.last
                let children = current?.children ?? Self.topLevel(tree)
                let parentSize = current?.size ?? container.used
                // 概况卡片随列表一起滚动，路径栏固定在顶部：窗口再小也能看到足够多的行。
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        if current == nil {
                            summary(tree: tree, container: container)
                        }
                        Section {
                            ForEach(children) { node in
                                NodeRow(node: node, parentSize: parentSize) {
                                    withAnimation(.snappy) { trail.append(node.id) }
                                }
                                .padding(.horizontal, 14)
                                Divider().padding(.leading, 58).padding(.trailing, 14)
                            }
                        } header: {
                            Breadcrumbs(nodes: nodes, total: current?.size ?? container.used) { depth in
                                withAnimation(.snappy) { trail = Array(trail.prefix(depth)) }
                            }
                            .background(.bar)
                            .overlay(alignment: .bottom) { Divider() }
                        }
                    }
                    .padding(.bottom, 12)
                    // 超宽窗口时限制内容宽度，名称和大小不会隔得太远。
                    .frame(maxWidth: 1180)
                    .frame(maxWidth: .infinity)
                }
                .id(trail.last ?? "root")
                .transition(.opacity)
            } else {
                analyzing
            }
        }
        .navigationTitle("空间分析")
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button("上一级", systemImage: "chevron.left") {
                    withAnimation(.snappy) { _ = trail.popLast() }
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(trail.isEmpty)
            }
            ToolbarItem {
                Button("重新分析", systemImage: "arrow.clockwise") { model.analyzeDisk() }
                    .disabled(model.isAnalyzing)
            }
        }
    }

    /// 把 id 路径解析成节点；某一层找不到时（例如重新分析后文件夹变小被合并）就停在上一层。
    static func resolve(_ trail: [String], in tree: DiskNode) -> [DiskNode] {
        var result: [DiskNode] = []
        var level = topLevel(tree)
        for id in trail {
            guard let node = level.first(where: { $0.id == id }), let children = node.children else { break }
            result.append(node)
            level = children
        }
        return result
    }

    private var analyzing: some View {
        let target = model.container?.volumes.first { $0.role == "Data" }?.used
            ?? model.volume.map { $0.total - $0.available } ?? 1
        return VStack(spacing: 14) {
            ProgressView(value: min(1, Double(model.analyzedBytes) / Double(max(target, 1))))
                .frame(width: 320)
            Text("正在统计整块磁盘… 已统计 \(Format.bytes(model.analyzedBytes))")
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Text("会遍历所有能读取的文件，通常需要半分钟左右。")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 顶部概况

    private func summary(tree: DiskNode, container: ContainerInfo) -> some View {
        let segments = Self.segments(tree: tree)
        let hidden = (tree.children ?? []).flatMap { $0.children ?? [] }.first { $0.id == "virtual:data-hidden" }?.size ?? 0
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                StatTile(title: "已用", value: container.used, symbol: "internaldrive.fill", color: .blue,
                         caption: "共 \(Format.bytes(container.capacity))")
                StatTile(title: "可用", value: container.free, symbol: "checkmark.circle.fill", color: .green,
                         caption: model.purgeable.flatMap { $0 > 0 ? "另有 \(Format.bytes($0)) 可自动清除" : nil })
                StatTile(title: "EasyClean 可清理", value: model.totalCleanable, symbol: "", color: .brand, useAppIcon: true,
                         caption: model.scanning.isEmpty ? "点下方分类查看" : "仍在扫描…")
            }
            if model.isAnalyzing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("正在更新分析结果…").font(.caption).foregroundStyle(.secondary)
                }
            }

            GeometryReader { proxy in
                HStack(spacing: 1) {
                    ForEach(segments) { segment in
                        Rectangle()
                            .fill(segment.color)
                            .frame(width: max(1, proxy.size.width * CGFloat(segment.size) / CGFloat(container.capacity)))
                            .help("\(segment.title)：\(Format.bytes(segment.size))")
                    }
                    Rectangle().fill(.quaternary)
                }
                .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            .frame(height: 18)

            FlowLegend(segments: segments + [Segment(id: "free", title: "可用", size: container.free, color: Color.secondary.opacity(0.25))])

            FlowLinks(model: model)

            if Double(hidden) > Double(container.used) * 0.05 {
                HStack {
                    Image(systemName: "lock")
                    Text("有 \(Format.bytes(hidden)) 受系统保护无法统计。授予“完全磁盘访问权限”后可以看到更多。")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("打开设置") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                    }
                    .buttonStyle(.link)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .card()
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    /// 列表顶层：把"数据"卷拆开，和顶部条形图一致。
    static func topLevel(_ tree: DiskNode) -> [DiskNode] {
        var nodes: [DiskNode] = []
        for top in tree.children ?? [] {
            if top.name == "数据" { nodes += top.children ?? [] } else { nodes.append(top) }
        }
        return nodes.sorted { $0.size > $1.size }
    }

    struct Segment: Identifiable {
        let id: String
        let title: String
        let size: Int64
        let color: Color
    }

    private static let palette: [Color] = [.blue, .teal, .indigo, .orange, .pink, .green, .purple, .yellow, .mint, .brown]

    /// 顶部条形图：数据卷的各个顶层部分 + 系统。
    static func segments(tree: DiskNode) -> [Segment] {
        topLevel(tree).enumerated().map { index, node in
            let label = DiskLabels.label(for: node)
            let color: Color = node.id == "virtual:data-hidden" ? .gray
                : node.id == "virtual:system" ? Color(nsColor: .darkGray)
                : palette[index % palette.count]
            return Segment(id: node.id, title: label.title, size: node.size, color: color)
        }
    }
}

private struct FlowLegend: View {
    let segments: [OverviewView.Segment]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(segments) { segment in
                HStack(spacing: 6) {
                    Circle().fill(segment.color).frame(width: 8, height: 8)
                    Text(segment.title).lineLimit(1)
                    Text(Format.bytes(segment.size)).foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.caption)
            }
        }
    }
}

// MARK: - 行

private struct Breadcrumbs: View {
    let nodes: [DiskNode]
    let total: Int64
    let jump: (Int) -> Void

    var body: some View {
        HStack(spacing: 4) {
            crumb("全部", systemImage: "internaldrive", isCurrent: nodes.isEmpty) { jump(0) }
            ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                crumb(DiskLabels.label(for: node).title, systemImage: nil, isCurrent: index == nodes.count - 1) {
                    jump(index + 1)
                }
            }
            Spacer(minLength: 12)
            if let current = nodes.last, !current.path.isEmpty {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: current.path)])
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .help("在访达中显示 \(current.path)")
            }
            Text(Format.bytes(total))
                .font(.callout.weight(.semibold).monospacedDigit())
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
    }

    private func crumb(_ title: String, systemImage: String?, isCurrent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title).lineLimit(1)
            }
            .font(.callout.weight(isCurrent ? .semibold : .regular))
            .foregroundStyle(isCurrent ? Color.primary : Color.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(isCurrent ? Color.secondary.opacity(0.12) : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isCurrent)
    }
}

private struct NodeRow: View {
    @Environment(AppModel.self) private var model
    let node: DiskNode
    let parentSize: Int64
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        let label = DiskLabels.label(for: node)
        let cleanable: (size: Int64, section: CleanSection?) =
            node.kind == .folder ? model.cleanableSize(under: node.path) : (0, nil)
        let fraction = Double(node.size) / Double(max(parentSize, 1))
        let canOpen = node.children != nil
        HStack(spacing: 10) {
            Image(systemName: label.symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .foregroundStyle(node.kind == .virtual ? Color.secondary : Color.accentColor)
                .background((node.kind == .virtual ? Color.secondary : Color.accentColor).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(label.title).fontWeight(.medium).lineLimit(1)
                    if node.kind == .folder, label.title != node.name {
                        Text(node.name).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                    }
                    if node.unreadable > 0 {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .help("其中有 \(node.unreadable) 个文件夹没有权限读取，未计入")
                    }
                }
                if let note = label.note {
                    Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            // 宽窗口显示完整信息；变窄时依次收起占比条、缩短“可清理”标签。
            ViewThatFits(in: .horizontal) {
                trailing(cleanable: cleanable, fraction: fraction, bar: true, compactTag: false)
                trailing(cleanable: cleanable, fraction: fraction, bar: false, compactTag: false)
                trailing(cleanable: cleanable, fraction: fraction, bar: false, compactTag: true)
            }
            .layoutPriority(1)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(canOpen ? (hovering ? Color.accentColor : Color.secondary) : .clear)
                .frame(width: 12)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .background(hovering && canOpen ? Color.accentColor.opacity(0.07) : .clear,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { if canOpen { open() } }
        .help(canOpen ? "点击查看里面的内容" : "")
        .contextMenu {
            if canOpen {
                Button("打开", action: open)
            }
            if node.kind == .folder || node.kind == .looseFiles, !node.path.isEmpty {
                Button("在访达中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)])
                }
                Button("拷贝路径") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(node.path, forType: .string)
                }
            }
        }
    }

    private func trailing(cleanable: (size: Int64, section: CleanSection?), fraction: Double,
                          bar: Bool, compactTag: Bool) -> some View {
        HStack(spacing: 10) {
            if cleanable.size > 0, let section = cleanable.section {
                Button {
                    model.currentSection = section
                } label: {
                    HStack(spacing: 4) {
                        BroomGlyph(size: 11)
                        Text(compactTag ? Format.bytes(cleanable.size) : "可清理 \(Format.bytes(cleanable.size))")
                    }
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.brand.opacity(0.12), in: Capsule())
                    .foregroundStyle(Color.brand)
                }
                .buttonStyle(.plain)
                .help("可清理 \(Format.bytes(cleanable.size))，在“\(section.title)”中查看")
            }
            if bar {
                ShareBar(fraction: fraction, color: node.kind == .virtual ? .gray : .accentColor)
                    .frame(width: 90, height: 6)
            }
            Text(fraction >= 0.001 ? fraction.formatted(.percent.precision(.fractionLength(fraction < 0.1 ? 1 : 0))) : "<0.1%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
            Text(Format.bytes(node.size))
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: 80, alignment: .trailing)
        }
        .fixedSize()
    }
}

private struct StatTile: View {
    let title: String
    let value: Int64
    let symbol: String
    let color: Color
    var useAppIcon = false
    var caption: String?

    var body: some View {
        HStack(spacing: 10) {
            if useAppIcon {
                AppIconImage(size: 34)
            } else {
                SymbolBadge(symbol: ItemStyle.Symbol(name: symbol, color: color), size: 34)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(Format.bytes(value))
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(.snappy, value: value)
                if let caption {
                    Text(caption).font(.caption2).foregroundStyle(.tertiary).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// “可清理”各分类的链接，窗口窄时自动换行。
private struct FlowLinks: View {
    let model: AppModel

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(CleanSection.cleanable) { section in
                Button {
                    model.currentSection = section
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: section.symbol)
                        Text(section.title)
                        Text(Format.bytes(model.total(section))).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    .lineLimit(1)
                }
                .buttonStyle(.link)
            }
        }
    }
}
