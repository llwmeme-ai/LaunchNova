import AppKit

/// 启动台专属全屏 / 悬浮面板：单窗口无缝全屏画布，支持按设置保留或隐藏程序坞，并配合原生 presentationOptions 彻底沉浸隐藏顶部状态栏
final class LauncherPanel: NSPanel {
    weak var interaction: InteractionController?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        configureFullScreenAppearance(hideDock: false)
    }

    // 文件夹越界或滚动后原 SwiftUI 单元格可能被移除，由面板继续接收拖动与松手。
    // 在同一窗口内接续拖动，同时保留原事件分发，让系统正常结束手势。
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            interaction?.beginPrimaryPress(modifiers: event.modifierFlags)
        case .scrollWheel where event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0:
            interaction?.interruptPress()
        case .rightMouseDown:
            interaction?.interruptPress()
        default:
            break
        }
        defer {
            if event.type == .leftMouseUp { interaction?.endPrimaryPress() }
        }

        if let interaction, interaction.needsPanelDragEvents,
           let content = contentView,
           event.type == .leftMouseDragged || event.type == .leftMouseUp {
            var point = content.convert(event.locationInWindow, from: nil)
            if !content.isFlipped { point.y = content.bounds.maxY - point.y }
            if event.type == .leftMouseUp {
                interaction.handleMouseUp(at: point, modifiers: event.modifierFlags)
            } else {
                interaction.handleMouseDragged(at: point, modifiers: event.modifierFlags)
            }
        }
        super.sendEvent(event)
    }

    /// 切换为全屏启动台形态
    /// - Parameter hideDock:
    ///   - false（默认）：层级置于程序坞下方（dockWindow - 1），保留程序坞优雅浮于画布上方，顶部状态栏交由系统原生 .autoHideMenuBar 彻底隐去
    ///   - true：层级升至 statusWindow + 1 并配合 [.hideMenuBar, .hideDock]，全屏彻底沉浸
    func configureFullScreenAppearance(hideDock: Bool) {
        // 不使用 .nonactivatingPanel，确保 LaunchNova 正式成为前台应用以激活系统原生 .autoHideMenuBar 沉浸式隐藏状态栏
        styleMask = [.borderless, .fullSizeContentView]
        if hideDock {
            level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        } else {
            level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        }
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = false
    }

    /// 切换为现代窗口形态
    func configureWindowedAppearance() {
        styleMask = [.borderless, .resizable, .fullSizeContentView]
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = true
        isMovableByWindowBackground = true
        minSize = NSSize(width: 720, height: 520)
        acceptsMouseMovedEvents = true
    }
}
