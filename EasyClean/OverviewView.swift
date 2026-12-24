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

    var body: some View {
        VStack(spacing: 0) {
            if let tree = model.diskTree, let container = model.container {
                summary(tree: tree, container: container)
                Divider()
                List {
                    OutlineGroup(Self.topLevel(tree), children: \.children) { node in
                        NodeRow(node: node, total: container.used)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            } else {
                analyzing
            }
        }
        .navigationTitle("空间分析")
        .toolbar {
            Button("重新分析", systemImage: "arrow.clockwise") { model.analyzeDisk() }
                .disabled(model.isAnalyzing)
        }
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
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("已用 \(Format.bytes(container.used))")
                    .font(.title2.weight(.semibold))
                Text("/ \(Format.bytes(container.capacity))，可用 \(Format.bytes(container.free))")
                    .foregroundStyle(.secondary)
                if let purgeable = model.purgeable, purgeable > 0 {
                    Text("（另有 \(Format.bytes(purgeable)) 可由系统自动清除）")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .help("APFS 快照、iCloud 已上传的本地副本等，系统需要空间时会自动删除")
                }
                Spacer()
                if model.isAnalyzing {
                    ProgressView().controlSize(.small)
                    Text("正在更新…").font(.caption).foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()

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

            HStack(spacing: 14) {
                Label("EasyClean 能清理 \(Format.bytes(model.totalCleanable))", systemImage: "sparkles")
                    .foregroundStyle(.tint)
                ForEach(CleanSection.cleanable) { section in
                    Button("\(section.title) \(Format.bytes(model.total(section)))") {
                        model.currentSection = section
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                }
            }

            if Double(hidden) > Double(container.used) * 0.05 {
                HStack {
                    Image(systemName: "lock")
                    Text("有 \(Format.bytes(hidden)) 受系统保护无法统计。授予“完全磁盘访问权限”后可以看到更多。")
                    Button("打开设置") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                    }
                    .buttonStyle(.link)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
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

private struct NodeRow: View {
    @Environment(AppModel.self) private var model
    let node: DiskNode
    let total: Int64

    var body: some View {
        let label = DiskLabels.label(for: node)
        let cleanable: (size: Int64, section: CleanSection?) =
            node.kind == .folder ? model.cleanableSize(under: node.path) : (0, nil)
        HStack(spacing: 10) {
            Image(systemName: label.symbol)
                .frame(width: 18)
                .foregroundStyle(node.kind == .virtual ? .secondary : Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(label.title).lineLimit(1)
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
            if cleanable.size > 0, let section = cleanable.section {
                Button("可清理 \(Format.bytes(cleanable.size))") { model.currentSection = section }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .help("在“\(section.title)”中查看")
            }
            ShareBar(fraction: Double(node.size) / Double(max(total, 1)))
                .frame(width: 60, height: 6)
            Text(Format.bytes(node.size))
                .monospacedDigit()
                .frame(width: 80, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .contextMenu {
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
}

private struct ShareBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(.tint).frame(width: max(2, proxy.size.width * min(1, fraction)))
            }
        }
    }
}
