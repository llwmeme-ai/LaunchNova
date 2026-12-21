import AppKit
import SwiftUI
import LaunchNovaCore

/// 整理布局独立窗口控制器（紧凑跨页 / 一键智能分类预览 / 按规则重排，执行前自动留存快照且可 ⌘Z 撤销）
@MainActor
final class ReorganizeWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let viewModel: LauncherViewModel

    init(viewModel: LauncherViewModel) {
        self.viewModel = viewModel
    }

    func show() {
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let root = ReorganizeSheetView(viewModel: viewModel) { [weak self] in
            self?.window?.close()
        }
        let hosting = NSHostingController(rootView: root)
        let win = NSWindow(contentViewController: hosting)
        win.title = L("dialog.reorganize")
        win.styleMask = [.titled, .closable]
        win.setContentSize(NSSize(width: 560, height: 500))
        win.center()
        win.delegate = self
        win.isReleasedWhenClosed = false
        window = win

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

struct ReorganizeSheetView: View {
    enum Mode: String, CaseIterable {
        case smartCategory = "一键智能分类"
        case compact = "跨页紧凑整理"
        case sortRule = "按规则重排"
    }

    let viewModel: LauncherViewModel
    var showsTitle = false
    let onClose: () -> Void

    @State private var selectedMode: Mode = .smartCategory
    @State private var groupAppleApps: Bool = true
    @State private var ruleSortMode: SortMode = .name
    @State private var ruleDirection: SortDirection = .ascending
    @State private var ruleFolderPlacement: FolderPlacement = .beforeApps
    @State private var ruleSortInsideFolders: Bool = true

    @State private var snapshotError: String?

    private var smartPreviews: [SmartFolderPreview] {
        CategoryMapper.previewSmartFolders(
            apps: viewModel.library.allApps,
            customizations: viewModel.library.layout.customizations,
            groupAppleApps: groupAppleApps
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if showsTitle {
                Text(L("dialog.reorganize")).font(.headline)
            }
            Picker("整理方式", selection: $selectedMode) {
                ForEach(Mode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Group {
                switch selectedMode {
                case .smartCategory:
                    smartCategorySection
                case .compact:
                    compactSection
                case .sortRule:
                    sortRuleSection
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            if let snapshotError {
                Text(snapshotError).foregroundStyle(.red)
            }
            Divider()

            HStack {
                Label("应用前将自动保存一份布局快照，并支持 ⌘Z 随时撤销", systemImage: "clock.arrow.circlepath")
                    .font(DesignSystem.Typography.sectionCaption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("common.cancel")) {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)

                Button("应用整理") {
                    do {
                        try applyReorganize()
                        onClose()
                    } catch {
                        snapshotError = "无法创建快照，未整理布局。\(error.localizedDescription)"
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 500)
    }

    private var smartCategorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("将 Apple 系统自带应用统一归入“系统应用”文件夹", isOn: $groupAppleApps)

            Text("分类预览（共 \(smartPreviews.count) 个文件夹，\(viewModel.library.allApps.count) 个应用）：")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(smartPreviews) { folder in
                        HStack {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(.secondary)
                            Text(folder.name)
                                .lineLimit(1)
                            Spacer()
                            Text("\(folder.appIDs.count)")
                                .font(DesignSystem.Typography.sectionCaption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor))
                        )
                    }
                }
            }
        }
    }

    private var compactSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("跨页紧凑整理")
                .font(.headline)
            Text("保留所有应用与文件夹的现有先后顺序，自动将后页条目向前移动，填满每页空余位置（当前每页 \(viewModel.preferences.pageCapacity) 个）。")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 8)
    }

    private var sortRuleSection: some View {
        Form {
            Picker("排序依据", selection: $ruleSortMode) {
                Text(L("sort.name")).tag(SortMode.name)
                Text(L("sort.use_count")).tag(SortMode.useCount)
                Text(L("sort.last_used")).tag(SortMode.lastUsed)
                Text(L("sort.date_added")).tag(SortMode.dateAdded)
                Text(L("sort.category")).tag(SortMode.category)
            }

            Picker("排序方向", selection: $ruleDirection) {
                Text(L("sort.ascending")).tag(SortDirection.ascending)
                Text(L("sort.descending")).tag(SortDirection.descending)
            }
            .pickerStyle(.segmented)

            Picker("文件夹位置", selection: $ruleFolderPlacement) {
                Text(L("folder_placement.before")).tag(FolderPlacement.beforeApps)
                Text(L("folder_placement.after")).tag(FolderPlacement.afterApps)
                Text(L("folder_placement.mixed")).tag(FolderPlacement.mixed)
            }

            Toggle("同时排序文件夹内部应用", isOn: $ruleSortInsideFolders)
        }
        .formStyle(.grouped)
    }

    private func applyReorganize() throws {
        let cap = viewModel.preferences.pageCapacity
        let newLayout: LaunchNovaCore.Layout
        let reason: String

        switch selectedMode {
        case .smartCategory:
            reason = "智能分类整理前"
            newLayout = CategoryMapper.applySmartFolders(
                previews: smartPreviews,
                existingLayout: viewModel.library.layout,
                capacity: cap
            )
        case .compact:
            reason = "跨页紧凑整理前"
            newLayout = LayoutEngine.compact(viewModel.library.layout, capacity: cap)
        case .sortRule:
            reason = "按规则重排前"
            newLayout = SortEngine.reorganizeCustomLayout(
                viewModel.library.layout,
                apps: viewModel.library.appsByID,
                usage: viewModel.library.usageSnapshot,
                mode: ruleSortMode,
                direction: ruleDirection,
                folderPlacement: ruleFolderPlacement,
                sortInsideFolders: ruleSortInsideFolders,
                capacity: cap
            )
        }

        try viewModel.library.createAutoSnapshot(reason: reason)
        viewModel.preferences.sortMode = .custom
        viewModel.applyLayoutChange(newLayout)
        viewModel.goToPage(0)
        viewModel.showToast("已完成布局整理（可按 ⌘Z 撤销）")
    }
}
