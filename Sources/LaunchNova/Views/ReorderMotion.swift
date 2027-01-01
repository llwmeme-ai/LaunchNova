import SwiftUI

/// 网格立刻切换到新格位，图标和文字从上一个可见位置一起滑入。
/// 动画只作用于绘制层，命中检测仍使用固定格位。
struct ReorderMotion: ViewModifier {
    let index: Int
    let columns: Int
    let step: CGSize
    let lift: CGSize?
    let speed: Double
    let dragging: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let lifted = lift != nil
        let spring = !reduceMotion && !lifted
            ? DesignSystem.Motion.scaled(.spring(response: 0.32, dampingFraction: 0.9), speed: speed)
            : nil

        // 提起时按网格绝对坐标跟随指针。即使松手或取消时改了格位，也能直线归位。
        let x = CGFloat(index % columns) * step.width
        let y = CGFloat(index / columns) * step.height
        content
            .scaleEffect(lifted ? 1.08 : 1)
            .offset(x: x + (lift?.width ?? 0), y: y + (lift?.height ?? 0))
            .animation(spring, value: lifted)
            .offset(x: -x, y: -y)
            .opacity(lifted ? 0 : 1)
            .transaction { $0.animation = nil }
            .modifier(SlotTravel(destination: index, columns: columns, step: step, slot: CGFloat(index)))
            .animation(nil, value: lifted)
            .animation(spring, value: dragging ? index : nil)
    }
}

/// 用连续的格位编号保留快速折返时的弹簧速度。换行时在两侧边缘淡出、接入，避免横穿整排。
struct SlotTravel: ViewModifier, Animatable {
    let destination: Int
    let columns: Int
    let step: CGSize
    var slot: CGFloat

    var animatableData: CGFloat {
        get { slot }
        set { slot = newValue }
    }

    var translation: CGSize {
        let row = Int(slot.rounded()) / columns
        let rows = row - destination / columns
        return CGSize(width: (slot - CGFloat(destination + rows * columns)) * step.width,
                      height: CGFloat(rows) * step.height)
    }

    var opacity: Double {
        let boundary = ((slot + 0.5) / CGFloat(columns)).rounded() * CGFloat(columns) - 0.5
        return min(1, abs(slot - boundary) * 2.5)
    }

    func body(content: Content) -> some View {
        content.offset(translation).opacity(opacity)
    }
}
