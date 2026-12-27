import AppKit
import SwiftUI
import LaunchNovaCore

/// 管理常驻单窗口 LauncherPanel 的展示、隐藏、原生沉浸式状态栏隐藏、多屏定位、键盘/手势事件与防误关机制
@MainActor
final class LauncherWindowController: NSObject, NSWindowDelegate {
    let viewModel: LauncherViewModel
    let interaction: InteractionController
    let panel: LauncherPanel

    /// 当弹出 NSMenu / NSAlert / 文件面板时递增，屏蔽 windowDidResignKey 误关闭启动台
    private var modalPresentationDepth: Int = 0
    private var localKeyMonitor: Any?
    private var localGestureMonitor: Any?
    private var hideWorkItem: DispatchWorkItem?
    private var isWindowShown: Bool = false
    /// 记录唤起启动台前的活跃应用，关闭时优雅把焦点交还给它
    private var previousFrontmostApp: NSRunningApplication?

    /// 供 TriggerCoordinator 注入本地手势双保险回调
    var onLocalGestureEvent: (@MainActor (NSEvent) -> Bool)?

    var isVisibleOnScreen: Bool {
        isWindowShown
    }

    init(viewModel: LauncherViewModel) {
        self.viewModel = viewModel
        self.interaction = InteractionController(viewModel: viewModel)
        let initialFrame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        self.panel = LauncherPanel(contentRect: initialFrame)
        super.init()

        interaction.windowController = self
        panel.interaction = interaction
        panel.delegate = self
        let hostingView = NSHostingView(rootView: LauncherRootView(viewModel: viewModel, interaction: interaction))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hostingView

        viewModel.onRequestDismiss = { [weak self] in
            self?.hide(restorePreviousApp: true)
        }
        viewModel.onRequestDismissWithoutRestore = { [weak self] in
            self?.hide(restorePreviousApp: false)
        }

        installMonitors()
    }

    deinit {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let gMonitor = localGestureMonitor {
            NSEvent.removeMonitor(gMonitor)
        }
    }

    /// 切换显示 / 隐藏
    func toggle() {
        if isWindowShown {
            hide(restorePreviousApp: true)
        } else {
            show()
        }
    }

    /// 瞬间展示启动台并播放柔和缩放淡入；全屏模式自动启用原生沉浸式隐藏顶部状态栏，默认保留底部程序坞可见
    func show() {
        prepareWindowForShowing()
        viewModel.isInteractiveGestureActive = false
        viewModel.isPresented = false
        viewModel.presentationProgress = 0.0

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        DispatchQueue.main.async { [weak self] in
            guard let self, self.isWindowShown else { return }
            withAnimation(DesignSystem.Motion.scaled(DesignSystem.Motion.openClose, speed: self.viewModel.preferences.animationSpeed)) {
                self.viewModel.isPresented = true
                self.viewModel.presentationProgress = 1.0
            }
        }
    }

    /// 开始多指跟手交互式过渡（opening = true 表示正在捏合渐进打开；false 表示正在张开/收拢渐进关闭）
    func beginInteractiveGesture(opening: Bool) {
        hideWorkItem?.cancel()
        hideWorkItem = nil

        if opening {
            prepareWindowForShowing()
            viewModel.isInteractiveGestureActive = true
            viewModel.isPresented = true
            viewModel.presentationProgress = 0.01
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        } else {
            guard isWindowShown else { return }
            viewModel.isInteractiveGestureActive = true
            viewModel.presentationProgress = 1.0
        }
    }

    /// 逐帧更新跟手进度（0.0 = 完全收起，1.0 = 完全展开）
    func updateInteractiveGesture(progress: CGFloat) {
        guard isWindowShown else { return }
        let clamped = min(max(progress, 0.0), 1.0)
        viewModel.presentationProgress = clamped
    }

    /// 松手后按最终判定以阻尼弹簧丝滑吸附至完全打开，或顺势柔和收起关闭
    func endInteractiveGesture(shouldStayOpen: Bool) {
        viewModel.isInteractiveGestureActive = false
        guard isWindowShown else { return }

        if shouldStayOpen {
            withAnimation(DesignSystem.Motion.scaled(.spring(response: 0.24, dampingFraction: 0.88), speed: viewModel.preferences.animationSpeed)) {
                viewModel.isPresented = true
                viewModel.presentationProgress = 1.0
            }
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        } else {
            hide(restorePreviousApp: true)
        }
    }

    private func prepareWindowForShowing() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        modalPresentationDepth = 0

        if !isWindowShown,
           let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousFrontmostApp = front
        }

        let screen = resolveTargetScreen()
        viewModel.prepareForPresentation(on: screen)

        let hideDock = viewModel.preferences.hideDockWhenActive
        let insets = computeScreenInsets(for: screen, hideDock: hideDock)
        viewModel.screenInsets = insets

        if viewModel.preferences.displayMode == .window {
            panel.configureWindowedAppearance()
            NSApp.presentationOptions = []
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let w: CGFloat = min(980, visible.width - 80)
            let h: CGFloat = min(690, visible.height - 80)
            let rect = NSRect(
                x: visible.midX - w / 2,
                y: visible.midY - h / 2,
                width: w,
                height: h
            )
            panel.setFrame(rect, display: true)
        } else {
            panel.configureFullScreenAppearance(hideDock: hideDock)
            let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            panel.setFrame(frame, display: true)

            if hideDock {
                NSApp.presentationOptions = [.hideMenuBar, .hideDock]
            } else {
                NSApp.presentationOptions = [.autoHideMenuBar]
            }
        }

        isWindowShown = true
        panel.alphaValue = 1.0
    }

    /// 播放反向动效后 orderOut 隐藏，恢复系统状态栏并视情况把焦点交还给原工作应用
    func hide(restorePreviousApp: Bool = false) {
        guard isWindowShown else { return }
        interaction.cancelPointerInteraction()
        viewModel.dialog = nil
        isWindowShown = false
        viewModel.isInteractiveGestureActive = false
        hideWorkItem?.cancel()

        // 立即恢复系统状态栏与程序坞展示选项
        NSApp.presentationOptions = []

        let duration = 0.17 / max(0.5, viewModel.preferences.animationSpeed)
        withAnimation(.easeOut(duration: duration)) {
            viewModel.isPresented = false
            viewModel.presentationProgress = 0.0
        }

        let prevApp = restorePreviousApp ? previousFrontmostApp : nil
        previousFrontmostApp = nil

        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isWindowShown else { return }
            self.panel.orderOut(nil)
            self.viewModel.didHide()
            if let prevApp, !prevApp.isTerminated {
                prevApp.activate()
            }
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.01, execute: work)
    }

    func beginModalPresentation() {
        modalPresentationDepth += 1
    }

    func endModalPresentation() {
        modalPresentationDepth = max(0, modalPresentationDepth - 1)
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        guard modalPresentationDepth == 0 else { return }
        // 用户主动切到其他应用或点击程序坞打开其他应用时，不要强行抢回焦点
        hide(restorePreviousApp: false)
    }

    // MARK: - 屏幕与避让安全区计算

    private func computeScreenInsets(for screen: NSScreen?, hideDock: Bool) -> ScreenLayoutInsets {
        guard let screen else { return ScreenLayoutInsets() }
        let frame = screen.frame
        let visible = screen.visibleFrame
        let menuBarH = max(0, frame.maxY - visible.maxY)
        let notchH = screen.safeAreaInsets.top
        let topSafe = max(menuBarH, notchH, 28)

        if hideDock {
            return ScreenLayoutInsets(topNotchAndMenuBar: topSafe, dockBottom: 0, dockLeft: 0, dockRight: 0)
        } else {
            let dockBottom = max(0, visible.minY - frame.minY)
            let dockLeft = max(0, visible.minX - frame.minX)
            let dockRight = max(0, frame.maxX - visible.maxX)
            return ScreenLayoutInsets(
                topNotchAndMenuBar: topSafe,
                dockBottom: dockBottom,
                dockLeft: dockLeft,
                dockRight: dockRight
            )
        }
    }

    private func resolveTargetScreen() -> NSScreen? {
        switch viewModel.preferences.targetScreen {
        case .cursor:
            let mouse = NSEvent.mouseLocation
            if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) {
                return screen
            }
            return NSScreen.main ?? NSScreen.screens.first
        case .main:
            return NSScreen.main ?? NSScreen.screens.first
        case .dock:
            if let dockScreen = NSScreen.screens.first(where: { screen in
                let bottomGap = screen.visibleFrame.minY - screen.frame.minY
                let leftGap = screen.visibleFrame.minX - screen.frame.minX
                let rightGap = screen.frame.maxX - screen.visibleFrame.maxX
                return bottomGap > 8 || leftGap > 8 || rightGap > 8
            }) {
                return dockScreen
            }
            return NSScreen.main ?? NSScreen.screens.first
        }
    }

    // MARK: - 键盘导航与本地多指手势双保险

    private func installMonitors() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyDown(event)
        }

        localGestureMonitor = NSEvent.addLocalMonitorForEvents(matching: .gesture) { [weak self] event in
            guard let self, self.isWindowShown else { return event }
            if self.onLocalGestureEvent?(event) == true {
                return nil
            }
            return event
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        guard isWindowShown, panel.isKeyWindow else { return event }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyCode = event.keyCode

        if viewModel.dragSession != nil || viewModel.marqueeSelection != nil {
            if keyCode == 53 { interaction.cancelPointerInteraction() }
            return nil
        }

        if let editor = panel.firstResponder as? NSTextView {
            // 无主菜单的启动台面板需要将标准编辑快捷键交给当前文本编辑器。
            if flags.intersection([.command, .control, .option, .shift]) == .command {
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "a": editor.selectAll(nil); return nil
                case "c": editor.copy(nil); return nil
                case "x": editor.cut(nil); return nil
                case "v": editor.paste(nil); return nil
                default: break
                }
            }
            if editor.hasMarkedText() { return event }
        }

        // 对话框内保留输入法、编辑快捷键及默认按钮，不把按键传给下层搜索或布局。
        if viewModel.dialog != nil {
            if keyCode == 53 {
                viewModel.dialog = nil
                return nil
            }
            return event
        }

        if flags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "z" {
            if !(panel.firstResponder is NSTextView) || (viewModel.openFolderID == nil && viewModel.searchQuery.isEmpty) {
                if flags.contains(.shift) {
                    viewModel.redo()
                } else {
                    viewModel.undo()
                }
                return nil
            }
        }

        interaction.interruptPress()
        if keyCode == 53, viewModel.isEditMode {
            viewModel.isEditMode = false
            return nil
        }

        if viewModel.openFolderID != nil {
            if keyCode == 53 {
                viewModel.closeOpenFolder()
                return nil
            }
            return event
        }

        if flags == .command, event.charactersIgnoringModifiers == "," {
            viewModel.onRequestOpenSettings?()
            return nil
        }

        if flags == .command, let chars = event.charactersIgnoringModifiers, let digit = Int(chars), digit >= 1 && digit <= 9 {
            if !viewModel.isSearching {
                viewModel.goToPage(digit - 1)
                return nil
            }
        }

        if keyCode == 53 {
            if !viewModel.searchQuery.isEmpty {
                viewModel.searchQuery = ""
                return nil
            }
            hide(restorePreviousApp: true)
            return nil
        }

        if viewModel.isSearching {
            guard flags.isDisjoint(with: [.command, .option, .control, .shift]) else { return event }
            let cols = max(1, viewModel.preferences.columns)
            switch keyCode {
            case 123:
                viewModel.moveSearchSelection(delta: -1)
                return nil
            case 124:
                viewModel.moveSearchSelection(delta: 1)
                return nil
            case 126:
                viewModel.moveSearchSelection(delta: -cols)
                return nil
            case 125:
                viewModel.moveSearchSelection(delta: cols)
                return nil
            case 36, 76:
                viewModel.launchSelectedSearchResult()
                return nil
            default:
                break
            }
        } else {
            if viewModel.preferences.displayMode == .fullScreenPaged, viewModel.searchQuery.isEmpty,
               flags.isDisjoint(with: [.command, .option, .control, .shift]) {
                if keyCode == 123 {
                    viewModel.previousPage()
                    return nil
                }
                if keyCode == 124 {
                    viewModel.nextPage()
                    return nil
                }
            }
        }

        if flags.isDisjoint(with: [.command, .control, .option]),
           !(panel.firstResponder is NSTextView),
           let chars = event.characters,
           !chars.isEmpty,
           chars.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }) {
            if chars != " " {
                viewModel.requestSearchFocus()
                viewModel.searchQuery.append(chars)
                return nil
            }
        }

        return event
    }
}
