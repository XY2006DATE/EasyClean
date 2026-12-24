//
//  ContentView.swift
//  EasyClean
//

import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar(section: $model.currentSection)
                .navigationSplitViewColumnWidth(min: 210, ideal: 230)
        } detail: {
            switch model.currentSection {
            case .overview:
                OverviewView()
            case let section?:
                SectionView(section: section)
                    .id(section)
            case nil:
                EmptyView()
            }
        }
        .task { model.scanAll() }
        .frame(minWidth: 880, minHeight: 560)
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Binding var section: CleanSection?

    var body: some View {
        List(selection: $section) {
            Section("分析") {
                row(.overview, value: model.container?.used, busy: model.isAnalyzing)
            }
            Section("清理") {
                ForEach(CleanSection.cleanable) { section in
                    row(section, value: model.total(section), busy: model.scanning.contains(section))
                }
            }
        }
        .safeAreaInset(edge: .bottom) { DiskStatus().padding(12) }
    }

    private func row(_ section: CleanSection, value: Int64?, busy: Bool) -> some View {
        NavigationLink(value: section) {
            HStack {
                Label(section.title, systemImage: section.symbol)
                Spacer()
                if busy {
                    ProgressView().controlSize(.mini)
                } else if let value, value > 0 {
                    Text(Format.bytes(value))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct DiskStatus: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // 有 APFS 容器信息时用它（和空间分析一致），否则退回卷的可用空间。
        let status: (available: Int64, total: Int64)? = model.container.map { ($0.free, $0.capacity) } ?? model.volume
        if let volume = status, volume.total > 0 {
            let used = Double(volume.total - volume.available) / Double(volume.total)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "internaldrive.fill").foregroundStyle(.secondary)
                    Text("Macintosh HD").font(.caption.weight(.semibold))
                    Spacer()
                    Text("\(Int(used * 100))%").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                ShareBar(fraction: used, color: used > 0.9 ? .red : used > 0.75 ? .orange : .accentColor)
                    .frame(height: 6)
                Text("可用 \(Format.bytes(volume.available))，共 \(Format.bytes(volume.total))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                if model.totalCleanable > 0 {
                    HStack(spacing: 4) {
                        BroomGlyph(size: 10)
                        Text("可清理 \(Format.bytes(model.totalCleanable))")
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Color.brand)
                }
            }
            .padding(10)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

// MARK: - Section

private struct ItemGroup: Identifiable {
    let name: String
    let items: [CleanItem]
    var id: String { name }
    var size: Int64 { items.reduce(0) { $0 + ($1.size ?? 0) } }
}

private struct SectionView: View {
    @Environment(AppModel.self) private var model
    let section: CleanSection
    @State private var confirming = false

    var body: some View {
        let items = model.visibleItems(section)
        let groups = Self.group(items, section: section)
        let largest = items.compactMap(\.size).max() ?? 1
        VStack(spacing: 0) {
            Header(section: section, itemCount: items.count)
            if items.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(groups) { group in
                        if groups.count > 1 {
                            Section {
                                rows(group, largest: largest)
                            } header: {
                                GroupHeader(group: group, section: section)
                            }
                        } else {
                            rows(group, largest: largest)
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
            footer
        }
        .navigationTitle(section.title)
        .toolbar {
            ToolbarItemGroup {
                Button("全选", systemImage: "checklist.checked") { model.selectAll(in: section) }
                    .help("全选（需谨慎和运行中的条目除外）")
                Button("取消全选", systemImage: "checklist.unchecked") { model.deselectAll(in: section) }
                Button("重新扫描", systemImage: "arrow.clockwise") { model.scan(section) }
                    .disabled(model.scanning.contains(section))
            }
        }
        .confirmationDialog(confirmTitle, isPresented: $confirming) {
            Button(model.moveToTrash ? "移到废纸篓" : "永久删除", role: .destructive) {
                Task { await model.clean(section) }
            }
        } message: {
            Text(confirmMessage)
        }
        .alert(resultTitle, isPresented: showResult) {
            Button("好") { model.lastResult = nil }
        } message: {
            Text(resultMessage)
        }
    }

    @ViewBuilder
    private func rows(_ group: ItemGroup, largest: Int64) -> some View {
        ForEach(group.items) { item in
            ItemRow(item: item, group: group.name, largest: largest)
        }
    }

    private static func group(_ items: [CleanItem], section: CleanSection) -> [ItemGroup] {
        let grouped = Dictionary(grouping: items) { ItemStyle.group(for: $0, in: section) }
        return grouped.map { ItemGroup(name: $0.key, items: $0.value) }
            .sorted { $0.size > $1.size }
    }

    @ViewBuilder private var emptyState: some View {
        if model.scanning.contains(section) {
            ProgressView("正在扫描…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView("没有可清理的内容", systemImage: "sparkles",
                                   description: Text(section == .projects && model.minimumAgeDays > 0
                                                     ? "试试放宽“未使用”时间筛选。" : "这里很干净。"))
        }
    }

    private var footer: some View {
        @Bindable var model = model
        let count = model.selectedItems(in: section).count
        let size = model.selectedSize(in: section)
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(count == 0 ? "勾选要清理的项目" : "已选 \(count) 项")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text(Format.bytes(size))
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(.snappy, value: size)
            }
            Spacer()
            Toggle("移到废纸篓", isOn: $model.moveToTrash)
                .toggleStyle(.checkbox)
                .help("关闭后将直接永久删除，空间立即释放")
            Button {
                confirming = true
            } label: {
                HStack(spacing: 6) {
                    if model.isCleaning {
                        ProgressView().controlSize(.small)
                    } else {
                        BroomGlyph(size: 13)
                    }
                    Text(count == 0 ? "清理" : "清理 \(Format.bytes(size))")
                }
                .frame(minWidth: 110)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(count == 0 || model.isCleaning)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var confirmTitle: String {
        "清理 \(model.selectedItems(in: section).count) 项，共 \(Format.bytes(model.selectedSize(in: section)))？"
    }

    private var confirmMessage: String {
        let selected = model.selectedItems(in: section)
        var lines = [model.moveToTrash
                     ? "可以在废纸篓中恢复。清空废纸篓后才会真正释放空间。"
                     : "删除后无法恢复。依赖和缓存可以通过重新安装或编译生成。"]
        let viaTool = selected.filter { !$0.action.supportsTrash }.count
        if viaTool > 0 {
            lines.append("其中 \(viaTool) 个模拟器或运行时会通过 Xcode 工具直接删除，不经过废纸篓。")
        }
        return lines.joined(separator: "\n")
    }

    private var showResult: Binding<Bool> {
        Binding(get: { model.lastResult != nil }, set: { if !$0 { model.lastResult = nil } })
    }

    private var resultTitle: String {
        guard let result = model.lastResult else { return "" }
        return result.failures.isEmpty ? "已清理 \(Format.bytes(result.freed))" : "部分条目未能清理"
    }

    private var resultMessage: String {
        guard let result = model.lastResult else { return "" }
        var lines = ["成功 \(result.removed.count) 项，释放 \(Format.bytes(result.freed))。"]
        if model.moveToTrash, !result.removed.isEmpty { lines.append("清空废纸篓后空间才会真正释放。") }
        for failure in result.failures.prefix(5) {
            lines.append("\(Format.abbreviatedPath(failure.url))：\(failure.message)")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Header

private struct Header: View {
    @Environment(AppModel.self) private var model
    let section: CleanSection
    let itemCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                SymbolBadge(symbol: ItemStyle.Symbol(name: section.symbol, color: .accentColor), size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(Format.bytes(model.total(section)))
                            .font(.title.weight(.semibold).monospacedDigit())
                            .contentTransition(.numericText())
                            .animation(.snappy, value: model.total(section))
                        Text("\(itemCount) 项可清理")
                            .foregroundStyle(.secondary)
                    }
                    // 不要用 fixedSize：计算窗口最小尺寸时宽度会被压到很窄，
                    // 文字逐字换行后高度暴涨，整个窗口内容会被撑大、上下错位。
                    Text(section.summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1...2)
                }
                Spacer()
                if model.scanning.contains(section) {
                    VStack(spacing: 4) {
                        ProgressView().controlSize(.small)
                        Text(model.isMeasuring(section) ? "计算大小…" : "扫描中…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if section == .projects { ProjectControls() }
        }
        .card()
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }
}

private struct GroupHeader: View {
    @Environment(AppModel.self) private var model
    let group: ItemGroup
    let section: CleanSection

    var body: some View {
        let symbol = ItemStyle.symbol(forGroup: group.name)
        let selectable = group.items.filter { !$0.caution && !$0.inUse }
        let allSelected = !selectable.isEmpty && selectable.allSatisfy { model.selection.contains($0.url) }
        HStack(spacing: 8) {
            Image(systemName: symbol.name).foregroundStyle(symbol.color)
            Text(group.name).font(.headline)
            Text("\(group.items.count) 项 · \(Format.bytes(group.size))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Spacer()
            if !selectable.isEmpty {
                Button(allSelected ? "取消本组" : "选择本组") {
                    for item in selectable {
                        if allSelected { model.selection.remove(item.url) } else { model.selection.insert(item.url) }
                    }
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct ProjectControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "folder").foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.projectRoots, id: \.self) { root in
                        HStack(spacing: 4) {
                            Text(Format.abbreviatedPath(root))
                            Button {
                                model.removeRoot(root)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("不再扫描这个目录")
                        }
                        .font(.caption)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(.quaternary, in: Capsule())
                    }
                    Button("添加目录", systemImage: "plus", action: addRoot)
                        .controlSize(.small)
                }
            }
            Picker("未使用", selection: $model.minimumAgeDays) {
                Text("全部").tag(0)
                Text("超过 1 个月").tag(30)
                Text("超过 3 个月").tag(90)
                Text("超过半年").tag(180)
            }
            .fixedSize()
            .help("只显示最近一段时间没有改动过的项目")
        }
    }

    private func addRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "扫描"
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach(model.addRoot)
    }
}

// MARK: - Row

private struct ItemRow: View {
    @Environment(AppModel.self) private var model
    let item: CleanItem
    let group: String
    let largest: Int64

    var body: some View {
        let isSelected = model.selection.contains(item.url)
        let selected = Binding(get: { isSelected }, set: { _ in model.toggle(item) })
        HStack(spacing: 12) {
            Toggle("", isOn: selected)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(item.inUse)
            icon
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.title).fontWeight(.medium).lineLimit(1)
                    tagView
                    statusBadge
                }
                HStack(spacing: 6) {
                    Text(item.detail).lineLimit(1).truncationMode(.middle)
                    if let age = Format.age(item.lastModified) {
                        Text("· \(age)").fixedSize()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            if let size = item.size {
                ShareBar(fraction: Double(size) / Double(max(largest, 1)),
                         color: ItemStyle.symbol(forGroup: group).color)
                    .frame(width: 56, height: 5)
                Text(Format.bytes(size))
                    .font(.body.monospacedDigit())
                    .foregroundStyle(size > 1 << 30 ? .primary : .secondary)
                    .frame(width: 84, alignment: .trailing)
            } else {
                ProgressView().controlSize(.small).frame(width: 148, alignment: .trailing)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .background(isSelected ? Color.accentColor.opacity(0.08) : .clear,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .opacity(item.inUse ? 0.6 : 1)
        .contentShape(Rectangle())
        .onTapGesture { model.toggle(item) }
        .contextMenu {
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                .disabled(!FileManager.default.fileExists(atPath: item.url.path))
            Button("拷贝路径") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.url.path, forType: .string)
            }
        }
    }

    @ViewBuilder private var icon: some View {
        if let image = ItemStyle.appIcon(for: item) {
            Image(nsImage: image).resizable().frame(width: 30, height: 30)
        } else {
            SymbolBadge(symbol: ItemStyle.symbol(forGroup: group), size: 28)
                .padding(1)
        }
    }

    /// 生态/分组以外的补充标签（例如 node_modules、iOS 27.0）。
    @ViewBuilder private var tagView: some View {
        let extra: String? = {
            let parts = item.tag.components(separatedBy: " · ")
            if parts.count > 1 { return parts.last }
            return item.tag == group || item.tag == "缓存" ? nil : item.tag
        }()
        if let extra {
            Text(extra)
                .font(.caption2.monospaced())
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(.quaternary, in: Capsule())
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var statusBadge: some View {
        if item.inUse {
            Label("运行中", systemImage: "play.circle.fill")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.green)
                .help("正在运行，关闭后才能清理")
        } else if item.caution {
            Label("谨慎", systemImage: "exclamationmark.triangle.fill")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.orange)
                .help("这里可能有你想保留的数据，默认不会被全选")
        }
    }
}

#Preview {
    ContentView().environment(AppModel())
}
