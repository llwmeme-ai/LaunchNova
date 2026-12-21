import SwiftUI
import LaunchNovaCore

/// 搜索结果网格视图：保持与主分页一致的高级视觉节奏，支持键盘焦点高亮与回车直达
struct SearchResultsView: View {
    let viewModel: LauncherViewModel
    let metrics: GridMetrics
    let isSnapshotMode: Bool

    var body: some View {
        let results = viewModel.searchResults

        if results.isEmpty {
            VStack(spacing: DesignSystem.Spacing.md) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(DesignSystem.Palette.labelSecondary.opacity(0.75))
                Text(L("search.no_results"))
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(DesignSystem.Palette.labelSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let maxVisible = min(results.count, metrics.pageCapacity)
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(0..<maxVisible, id: \.self) { idx in
                    let result = results[idx]
                    let app = result.app
                    let center = metrics.center(forIndex: idx)
                    let layout = viewModel.library.layout

                    AppTileView(
                        app: app,
                        displayName: layout.displayName(for: app),
                        customIconFile: layout.customizations[app.id]?.customIconFile,
                        iconSize: metrics.effectiveIconSize,
                        labelFontSize: CGFloat(viewModel.preferences.labelFontSize),
                        showLabel: viewModel.preferences.showLabels,
                        isRunning: viewModel.library.isRunning(app),
                        isNew: layout.isAppNew(app.id),
                        isHovered: viewModel.hoveredItemID == "search:\(app.id)",
                        isPressed: false,
                        isSelected: false,
                        isFocused: idx == viewModel.selectedSearchIndex,
                        isSnapshotMode: isSnapshotMode,
                        iconProvider: viewModel.library.iconProvider
                    )
                    .position(x: center.x, y: center.y)
                    .onHover { hovering in
                        guard !isSnapshotMode else { return }
                        if hovering {
                            viewModel.hoveredItemID = "search:\(app.id)"
                            viewModel.selectedSearchIndex = idx
                        } else if viewModel.hoveredItemID == "search:\(app.id)" {
                            viewModel.hoveredItemID = nil
                        }
                    }
                    .onTapGesture {
                        viewModel.launchApp(app)
                    }
                }
            }
            .frame(width: metrics.containerSize.width, height: metrics.containerSize.height)
        }
    }
}
