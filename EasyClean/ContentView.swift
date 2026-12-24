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
                .navigationSplitViewColumnWidth(min: 200, ideal: 220)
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
        .frame(minWidth: 820, minHeight: 520)
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Binding var section: CleanSection?

    var body: some View {
        List(selection: $section) {
            ForEach(CleanSection.allCases) { section in
                NavigationLink(value: section) {
                    HStack {
                        Label(section.title, systemImage: section.symbol)
                        Spacer()
                        if model.scanning.contains(section) || (section == .overview && model.isAnalyzing) {
                            ProgressView().controlSize(.mini)
                        }
                        Text(Format.bytes(section == .overview ? (model.container?.used ?? 0) : model.total(section)))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { DiskStatus().padding() }
    }
}

private struct DiskStatus: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // 有 APFS 容器信息时用它（和空间分析一致），否则退回卷的可用空间。
        let status: (available: Int64, total: Int64)? = model.container.map { ($0.free, $0.capacity) } ?? model.volume
        if let volume = status, volume.total > 0 {
            let used = Double(volume.total - volume.available) / Double(volume.total)
            VStack(alignment: .leading, spacing: 6) {
                Text("磁盘可用 \(Format.bytes(volume.available))")
                    .font(.caption.weight(.medium))
                ProgressView(value: used)
                    .tint(used > 0.9 ? .red : .accentColor)
                Text("共 \(Format.bytes(volume.total))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Section

private struct SectionView: View {
    @Environment(AppModel.self) private var model
    let section: CleanSection
    @State private var confirming = false

    var body: some View {
        let items = model.visibleItems(section)
        VStack(spacing: 0) {
            Header(section: section)
            Divider()
            if items.isEmpty {
                emptyState
            } else {
                List(items) { item in
                    ItemRow(item: item)
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
            Divider()
            footer
        }
        .navigationTitle(section.title)
        .toolbar {
            ToolbarItemGroup {
                Button("全选", systemImage: "checklist.checked") { model.selectAll(in: section) }
                    .help("全选（需谨慎的条目除外）")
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
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("已选 \(count) 项")
                    .font(.callout)
                Text(Format.bytes(model.selectedSize(in: section)))
                    .font(.title3.weight(.semibold).monospacedDigit())
            }
            Spacer()
            Toggle("移到废纸篓", isOn: $model.moveToTrash)
                .toggleStyle(.checkbox)
                .help("关闭后将直接永久删除，空间立即释放")
            Button {
                confirming = true
            } label: {
                if model.isCleaning {
                    ProgressView().controlSize(.small).frame(width: 60)
                } else {
                    Text("清理").frame(width: 60)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(count == 0 || model.isCleaning)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(section.summary)
                    .foregroundStyle(.secondary)
                Spacer()
                if model.isMeasuring(section) {
                    ProgressView().controlSize(.small)
                    Text("正在计算大小…").font(.caption).foregroundStyle(.secondary)
                }
            }
            if section == .projects { ProjectControls() }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

private struct ProjectControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(alignment: .center, spacing: 8) {
            Text("扫描目录").font(.callout.weight(.medium))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.projectRoots, id: \.self) { root in
                        HStack(spacing: 4) {
                            Image(systemName: "folder")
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
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.quaternary, in: Capsule())
                    }
                    Button("添加…", systemImage: "plus", action: addRoot)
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

    var body: some View {
        let selected = Binding(get: { model.selection.contains(item.url) }, set: { _ in model.toggle(item) })
        HStack(spacing: 12) {
            Toggle("", isOn: selected)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(item.inUse)
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title).fontWeight(.medium).lineLimit(1)
                    Text(item.tag)
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.tint.opacity(0.15), in: Capsule())
                    if item.inUse {
                        Label("运行中", systemImage: "play.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.green)
                            .help("正在运行，关闭后才能清理")
                    } else if item.caution {
                        Label("谨慎", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .help("这里可能有你想保留的数据，默认不会被全选")
                    }
                }
                HStack(spacing: 6) {
                    Text(item.detail).lineLimit(1).truncationMode(.middle)
                    if let age = Format.age(item.lastModified) {
                        Text("· \(age)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if let size = item.size {
                Text(Format.bytes(size))
                    .font(.body.monospacedDigit())
                    .foregroundStyle(size > 1 << 30 ? .primary : .secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.vertical, 3)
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
}

#Preview {
    ContentView().environment(AppModel())
}
