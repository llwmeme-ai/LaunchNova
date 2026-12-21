import SwiftUI
import LaunchNovaCore

/// 顶部一体式极简暗调通透玻璃搜索胶囊（将排序与主菜单精致融入胶囊右侧，零多余浮块）
struct SearchBarView: View {
    @Bindable var viewModel: LauncherViewModel
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.82))
                .shadow(color: DesignSystem.Palette.labelShadow, radius: 2, x: 0, y: 1)

            if viewModel.isSnapshotMode {
                Text(viewModel.searchQuery.isEmpty ? L("search.placeholder") : viewModel.searchQuery)
                    .font(DesignSystem.Typography.searchInput)
                    .foregroundStyle(viewModel.searchQuery.isEmpty ? Color.white.opacity(0.72) : DesignSystem.Palette.labelPrimary)
                    .shadow(color: DesignSystem.Palette.labelShadow, radius: 2, x: 0, y: 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(
                    "",
                    text: $viewModel.searchQuery,
                    prompt: Text(L("search.placeholder"))
                        .foregroundStyle(Color.white.opacity(0.72))
                )
                .textFieldStyle(.plain)
                .font(DesignSystem.Typography.searchInput)
                .foregroundStyle(DesignSystem.Palette.labelPrimary)
                .shadow(color: DesignSystem.Palette.labelShadow, radius: 2, x: 0, y: 1)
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
                        .foregroundStyle(Color.white.opacity(0.60))
                }
                .buttonStyle(.plain)
            }

            // 胶囊内右侧集成轻量操作图标（排序 + 更多）
            if viewModel.isSnapshotMode {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.65))
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.70))
                }
            } else {
                HStack(spacing: 6) {
                    sortMenuButton
                    moreMenuButton
                }
            }
        }
        .padding(.leading, 15)
        .padding(.trailing, 12)
        .frame(width: DesignSystem.Spacing.searchBarWidth, height: DesignSystem.Spacing.searchBarHeight)
        .novaGlass(in: Capsule(), darkness: 0.28, isSnapshotMode: viewModel.isSnapshotMode)
        .shadow(color: Color.black.opacity(0.18), radius: 12, x: 0, y: 4)
        .onChange(of: viewModel.searchFocusToken) { _, _ in
            isSearchFocused = true
        }
        .onChange(of: viewModel.isPresented) { _, presented in
            if !presented {
                isSearchFocused = false
            }
        }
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
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.72))
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("排序方式")
    }

    private var moreMenuButton: some View {
        Menu {
            Button(L("menu.reorganize")) {
                viewModel.onRequestOpenReorganize?()
            }
            Button(L("context.edit_mode")) {
                withAnimation(DesignSystem.Motion.quick) {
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
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.78))
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多选项")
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
