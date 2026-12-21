import SwiftUI

/// 只在下方还有内容时显示提示，不接管鼠标或触控板事件。
struct VerticalScrollHint: ViewModifier {
    var footerHeight: CGFloat = 32
    @State private var hasMore = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height > geometry.containerSize.height + 1 &&
                    geometry.contentSize.height > geometry.visibleRect.maxY + 1
            } action: { _, more in
                hasMore = more
            }
            .padding(.bottom, footerHeight)
            .overlay(alignment: .bottom) {
                if hasMore {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.down")
                        Text(L("common.scroll_down"))
                    }
                    .font(DesignSystem.Typography.sectionCaption)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 4)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 8)
                    .allowsHitTesting(false)
                }
            }
    }
}
