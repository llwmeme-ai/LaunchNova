import AppKit
import SwiftUI

/// 透明 AppKit 全屏指针输入层：
/// 覆盖全屏并精准放行搜索栏、常用条与底部页码胶囊矩形，确保其余任意空白区域点击 100% 关闭启动台，
/// 同时稳定承接拖拽重排、框选、悬停、右键菜单与触控板跟手翻页。
struct InputCaptureView: NSViewRepresentable {
    let controller: InteractionController
    let passthroughRects: [CGRect]
    let isEnabled: Bool

    func makeNSView(context: Context) -> PointerOverlayNSView {
        let view = PointerOverlayNSView()
        view.controller = controller
        view.passthroughRects = passthroughRects
        view.isCaptureEnabled = isEnabled
        return view
    }

    func updateNSView(_ nsView: PointerOverlayNSView, context: Context) {
        nsView.controller = controller
        nsView.passthroughRects = passthroughRects
        nsView.isCaptureEnabled = isEnabled
    }
}

final class PointerOverlayNSView: NSView {
    weak var controller: InteractionController?
    /// 需要透传给下层 SwiftUI 控件（搜索胶囊、常用栏、底部页码胶囊）的矩形列表（左上角原点坐标系）
    var passthroughRects: [CGRect] = []
    var isCaptureEnabled: Bool = true
    private var trackingArea: NSTrackingArea?

    /// 使用翻转坐标系（左上角原点），与 SwiftUI 和 GridMetrics 完全一致
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    /// 命中搜索栏/页码等 SwiftUI 控件时返回 nil 透传；其余全屏（网格与一切空白处）全部由本层精准接管
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isCaptureEnabled else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        for rect in passthroughRects where rect.contains(local) {
            return nil
        }
        return self
    }

    override func mouseMoved(with event: NSEvent) {
        guard isCaptureEnabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        MainActor.assumeIsolated {
            controller?.handleMouseMoved(at: pt)
        }
    }

    override func mouseExited(with event: NSEvent) {
        MainActor.assumeIsolated {
            controller?.handleMouseExited()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isCaptureEnabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        MainActor.assumeIsolated {
            controller?.handleMouseDown(at: pt, modifiers: event.modifierFlags)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isCaptureEnabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        MainActor.assumeIsolated {
            controller?.handleMouseDragged(at: pt, modifiers: event.modifierFlags)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard isCaptureEnabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        MainActor.assumeIsolated {
            controller?.handleMouseUp(at: pt, modifiers: event.modifierFlags)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard isCaptureEnabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        MainActor.assumeIsolated {
            controller?.handleRightMouseDown(event: event, in: self, at: pt)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard isCaptureEnabled else {
            super.scrollWheel(with: event)
            return
        }
        MainActor.assumeIsolated {
            controller?.handleScrollWheel(event)
        }
    }
}
