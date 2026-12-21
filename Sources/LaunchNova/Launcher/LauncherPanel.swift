import AppKit

/// 启动台专属全屏 / 悬浮面板：单窗口无缝全屏画布，支持按设置保留或隐藏程序坞，并配合原生 presentationOptions 彻底沉浸隐藏顶部状态栏
final class LauncherPanel: NSPanel {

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
