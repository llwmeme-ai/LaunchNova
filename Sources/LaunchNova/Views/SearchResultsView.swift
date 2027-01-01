import SwiftUI
import LaunchNovaCore

/// 搜索只使用一个可滚动的结果集，键盘和鼠标都可以访问首屏以外的应用。
struct SearchResultsView: View {
    let viewModel: LauncherViewModel
    let interaction: InteractionController
    let metrics: GridMetrics
    let isSnapshotMode: Bool
    let onBackgroundTap: () -> Void

    var body: some View {
        let results = viewModel.searchResults
        if results.isEmpty {
            VStack(spacing: DesignSystem.Spacing.md) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 30, weight: .medium))
                Text(L("search.no_results"))
                    .font(.system(size: 16, weight: .medium))
            }
            .foregroundStyle(DesignSystem.Palette.labelPrimary)
            .padding(28)
            .novaGlass(in: RoundedRectangle(cornerRadius: 24), darkness: 0.48, isSnapshotMode: isSnapshotMode)
        } else if isSnapshotMode {
            // 离屏渲染没有滚动视口，按主网格坐标绘制可见区域。
            ZStack(alignment: .topLeading) {
                ForEach(0..<min(results.count, metrics.pageCapacity), id: \.self) { index in
                    tile(results[index].app, index: index)
                        .position(metrics.center(forIndex: index))
                }
            }
            .frame(width: metrics.containerSize.width, height: metrics.containerSize.height)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: metrics.columns),
                        spacing: 0
                    ) {
                        ForEach(results.indices, id: \.self) { index in
                            let app = results[index].app
                            tile(app, index: index)
                                .accessibilityAddTraits(index == viewModel.selectedSearchIndex ? .isSelected : [])
                                .onHover { hovering in
                                    let id = "search:\(app.id)"
                                    if hovering {
                                        viewModel.hoveredItemID = id
                                        interaction.trackBadgeHover(app.id, searching: true)
                                    } else {
                                        interaction.cancelBadgeHover(for: app.id)
                                        if viewModel.hoveredItemID == id { viewModel.hoveredItemID = nil }
                                    }
                                }
                                .onDisappear { interaction.cancelBadgeHover(for: app.id) }
                                .onTapGesture { interaction.activateTile(app) }
                                .modifier(EditableAppTile(app: app, interaction: interaction))
                                .overlay { ItemMenuOverlay(item: .app(app.id), interaction: interaction) }
                                .frame(height: max(metrics.cellHeight, metrics.effectiveIconSize + metrics.labelHeightEstimate + 32))
                                .id(index)
                        }
                    }
                    .padding(.horizontal, metrics.horizontalPadding)
                    .frame(minHeight: metrics.gridRect.height, alignment: .top)
                    .background(Color.clear.contentShape(Rectangle()).onTapGesture(perform: onBackgroundTap))
                }
                .onChange(of: viewModel.selectedSearchIndex) { _, index in
                    proxy.scrollTo(index)
                }
                .onChange(of: viewModel.searchQuery) { _, _ in
                    proxy.scrollTo(0, anchor: .top)
                }
            }
            .padding(.top, metrics.topInset)
            .padding(.bottom, metrics.bottomInset)
        }
    }

    private func tile(_ app: AppRecord, index: Int) -> some View {
        let layout = viewModel.library.layout
        return AppTileView(
            app: app,
            displayName: layout.displayName(for: app),
            customIconFile: layout.customizations[app.id]?.customIconFile,
            iconSize: metrics.effectiveIconSize,
            maxLabelWidth: metrics.cellWidth - 16,
            labelFontSize: metrics.labelFontSize,
            showLabel: viewModel.preferences.showLabels,
            isRunning: viewModel.library.isRunning(app),
            isNew: viewModel.library.showsNewBadge(app.id),
            isHovered: viewModel.hoveredItemID == "search:\(app.id)",
            isPressed: false,
            isSelected: false,
            isFocused: index == viewModel.selectedSearchIndex,
            isSnapshotMode: isSnapshotMode,
            iconProvider: viewModel.library.iconProvider
        )
    }
}
