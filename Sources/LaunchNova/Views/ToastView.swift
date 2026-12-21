import SwiftUI

/// 底部轻量玻璃提示条
struct ToastView: View {
    let message: String
    let isSnapshotMode: Bool

    var body: some View {
        Text(message)
            .font(DesignSystem.Typography.toast)
            .foregroundStyle(DesignSystem.Palette.labelPrimary)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .novaGlass(in: Capsule(), darkness: 0.52, isSnapshotMode: isSnapshotMode)
            .shadow(color: DesignSystem.Palette.panelShadow, radius: 14, x: 0, y: 6)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
