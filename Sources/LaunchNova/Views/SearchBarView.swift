import SwiftUI
import LaunchNovaCore

/// 顶部一体式极简暗调通透玻璃搜索胶囊（将排序与主菜单精致融入胶囊右侧，零多余浮块）
struct SearchBarView: View {
    @Bindable var viewModel: LauncherViewModel
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.82))
                .shadow(color: DesignSystem.Palette.labelShadow, radius: 2, x: 0, y: 1)

            if viewModel.isSnapshotMode {
                Text(viewModel.searchQuery.isEmpty ? L("search.placeholder") : viewModel.searchQuery)
                    .font(DesignSystem.Typography.searchInput)
                    .foregroundStyle(viewModel.searchQuery.isEmpty ? DesignSystem.Palette.labelSecondary : DesignSystem.Palette.labelPrimary)
                    .shadow(color: DesignSystem.Palette.labelShadow, radius: 2, x: 0, y: 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(
                    "",
                    text: $viewModel.searchQuery,
                    prompt: Text(L("search.placeholder"))
                        .foregroundStyle(DesignSystem.Palette.labelSecondary)
                )
                .textFieldStyle(.plain)
                .accessibilityLabel(L("search.placeholder"))
                .font(DesignSystem.Typography.searchInput)
                .foregroundStyle(DesignSystem.Palette.labelPrimary)
                // 系统编辑器会额外降低占位符的不透明度，空输入时补偿亮度并保留输入法标记文本。
                .brightness(viewModel.searchQuery.isEmpty ? 0.22 : 0)
                .focused($isSearchFocused)
                .onSubmit {
                    viewModel.launchSelectedSearchResult()
                }
            }

            if !viewModel.searchQuery.isEmpty {
                Button {
                    viewModel.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(DesignSystem.Palette.labelSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
            }

            Rectangle()
                .fill(Color.white.opacity(0.28))
                .frame(width: 1, height: 17)
            HStack(spacing: 2) {
                if viewModel.isSnapshotMode {
                    sortLabel
                    moreLabel
                } else {
                    sortMenuButton
                    moreMenuButton
                }
            }
            // 原生无边框菜单会把标签压回系统行高，按钮样式保留整块点击区域。
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.leading, 15)
        .padding(.trailing, 6)
        .frame(width: DesignSystem.Spacing.searchBarWidth, height: DesignSystem.Spacing.searchBarHeight)
        .novaGlass(in: Capsule(), darkness: 0.54, isSnapshotMode: viewModel.isSnapshotMode)
        .shadow(color: Color.black.opacity(0.18), radius: 12, x: 0, y: 4)
        .onChange(of: viewModel.searchFocusToken) { _, _ in
            isSearchFocused = true
        }
        // 回到网格时先恢复空搜索框的焦点，避免首个字符在编辑器接管时被全选覆盖。
        .onChange(of: viewModel.isPresented && viewModel.openFolderID == nil && viewModel.dialog == nil) { _, visible in
            isSearchFocused = visible && viewModel.searchQuery.isEmpty && !viewModel.isEditMode
        }
    }

    private var sortTitle: String {
        L("menu.sort", sortModeTitle(viewModel.preferences.sortMode))
    }

    private var sortSymbol: String {
        if viewModel.preferences.sortMode == .custom { return "arrow.up.arrow.down" }
        return viewModel.preferences.sortDirection == .ascending ? "arrow.up" : "arrow.down"
    }

    private var sortLabel: some View {
        actionLabel(sortTitle, symbol: sortSymbol)
    }

    private var moreLabel: some View {
        actionLabel(L("menu.more"), symbol: "ellipsis.circle")
    }

    private func actionLabel(_ title: String, symbol: String) -> some View {
        Text("\(Image(systemName: symbol))  \(title)")
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(DesignSystem.Palette.labelPrimary)
            .padding(.horizontal, 9)
            .frame(height: 38)
            .contentShape(Rectangle())
    }

    private var sortMenuButton: some View {
        Menu {
            ForEach(SortMode.allCases, id: \.self) { mode in
                Button {
                    viewModel.preferences.sortMode = mode
                } label: {
                    HStack {
                        Text(sortModeTitle(mode))
                        if viewModel.preferences.sortMode == mode {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }

            if viewModel.preferences.sortMode != .custom {
                Divider()
                Button {
                    viewModel.preferences.sortDirection = .ascending
                } label: {
                    HStack {
                        Text(L("sort.ascending"))
                        if viewModel.preferences.sortDirection == .ascending {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                Button {
                    viewModel.preferences.sortDirection = .descending
                } label: {
                    HStack {
                        Text(L("sort.descending"))
                        if viewModel.preferences.sortDirection == .descending {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            sortLabel
        }
        .accessibilityLabel(sortDescription)
        .help(sortDescription)
    }

    private var sortDescription: String {
        guard viewModel.preferences.sortMode != .custom else { return sortTitle }
        let direction = L(viewModel.preferences.sortDirection == .ascending ? "sort.ascending" : "sort.descending")
        return "\(sortTitle) · \(direction)"
    }

    private var moreMenuButton: some View {
        Menu {
            Button(L("menu.reorganize")) {
                viewModel.onRequestOpenReorganize?()
            }
            Button(L("context.edit_mode")) {
                withAnimation(DesignSystem.Motion.quick) {
                    viewModel.searchQuery = ""
                    viewModel.isEditMode.toggle()
                }
            }
            if viewModel.canUndo {
                Button(L("common.undo")) {
                    viewModel.undo()
                }
            }
            if viewModel.canRedo {
                Button(L("common.redo")) {
                    viewModel.redo()
                }
            }
            Divider()
            Button(L("menu.settings")) {
                viewModel.onRequestOpenSettings?()
            }
        } label: {
            moreLabel
        }
        .accessibilityLabel(L("menu.more"))
        .help(L("menu.more"))
    }

    private func sortModeTitle(_ mode: SortMode) -> String {
        switch mode {
        case .custom: return L("sort.custom")
        case .name: return L("sort.name")
        case .dateAdded: return L("sort.date_added")
        case .lastUsed: return L("sort.last_used")
        case .useCount: return L("sort.use_count")
        case .category: return L("sort.category")
        }
    }
}
