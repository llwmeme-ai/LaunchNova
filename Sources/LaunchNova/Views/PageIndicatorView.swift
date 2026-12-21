import SwiftUI

/// 底部精致细玻璃胶囊页码指示器
struct PageIndicatorView: View {
    let pageCount: Int
    let currentPage: Int
    let isSnapshotMode: Bool
    let onSelectPage: (Int) -> Void

    var body: some View {
        if pageCount > 1 {
            HStack(spacing: 0) {
                ForEach(0..<pageCount, id: \.self) { idx in
                    Button {
                        withAnimation(DesignSystem.Motion.standard) {
                            onSelectPage(idx)
                        }
                    } label: {
                        Circle()
                            .fill(idx == currentPage ? DesignSystem.Palette.pageDotActive : DesignSystem.Palette.pageDotInactive)
                            .frame(
                                width: DesignSystem.Metrics.pageDotDiameter,
                                height: DesignSystem.Metrics.pageDotDiameter
                            )
                            .scaleEffect(idx == currentPage ? 1.12 : 1.0)
                            .frame(width: DesignSystem.Metrics.pageDotDiameter + DesignSystem.Metrics.pageDotSpacing, height: 22)
                            .contentShape(Rectangle())
                            .animation(isSnapshotMode ? nil : DesignSystem.Motion.quick, value: currentPage)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("第 \(idx + 1) 页，共 \(pageCount) 页")
                    .accessibilityAddTraits(idx == currentPage ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 3)
            .novaGlass(in: Capsule(), darkness: 0.44, isSnapshotMode: isSnapshotMode)
        }
    }
}
