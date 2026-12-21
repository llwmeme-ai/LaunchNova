import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "general"
    case appearance = "appearance"
    case triggers = "triggers"
    case sort = "sort"
    case apps = "apps"
    case data = "data"
    case permissions = "permissions"
    case about = "about"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "通用"
        case .appearance: return "外观"
        case .triggers: return "唤起"
        case .sort: return "排序与整理"
        case .apps: return "应用"
        case .data: return "数据与备份"
        case .permissions: return "权限"
        case .about: return "关于"
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape.fill"
        case .appearance: return "sparkles.rectangle.stack.fill"
        case .triggers: return "command"
        case .sort: return "arrow.up.arrow.down"
        case .apps: return "square.grid.2x2.fill"
        case .data: return "externaldrive.fill"
        case .permissions: return "hand.raised.fill"
        case .about: return "info.circle.fill"
        }
    }

    var badgeColor: Color {
        switch self {
        case .general: return .gray
        case .appearance: return .indigo
        case .triggers: return .blue
        case .sort: return .teal
        case .apps: return .orange
        case .data: return .green
        case .permissions: return .red
        case .about: return .secondary
        }
    }
}

/// 仿 macOS 系统设置独立窗口控制器
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let viewModel: LauncherViewModel
    private let triggers: TriggerCoordinator
    private let onSystemUIChanged: @MainActor () -> Void
    private let onOpenReorganize: @MainActor () -> Void
    private var selectedTabBinding: SettingsTab = .general

    init(
        viewModel: LauncherViewModel,
        triggers: TriggerCoordinator,
        onSystemUIChanged: @escaping @MainActor () -> Void,
        onOpenReorganize: @escaping @MainActor () -> Void
    ) {
        self.viewModel = viewModel
        self.triggers = triggers
        self.onSystemUIChanged = onSystemUIChanged
        self.onOpenReorganize = onOpenReorganize
    }

    func show(initialTab: String? = nil) {
        if let tabStr = initialTab, let tab = SettingsTab(rawValue: tabStr) {
            selectedTabBinding = tab
        }

        if let existing = window {
            let hosting = NSHostingController(rootView: makeRootView())
            existing.contentViewController = hosting
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: makeRootView())
        let win = NSWindow(contentViewController: hosting)
        win.title = "LaunchNova 设置"
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        win.toolbarStyle = .unified
        win.setContentSize(NSSize(width: 820, height: 580))
        win.minSize = NSSize(width: 720, height: 500)
        win.center()
        win.delegate = self
        win.isReleasedWhenClosed = false
        window = win

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeRootView() -> SettingsRootView {
        SettingsRootView(
            initialTab: selectedTabBinding,
            viewModel: viewModel,
            triggers: triggers,
            onSystemUIChanged: onSystemUIChanged,
            onOpenReorganize: onOpenReorganize
        )
    }

    func windowWillClose(_ notification: Notification) {
        triggers.systemKeyTap.update(
            enableF4: viewModel.preferences.enableF4Key,
            pinchMode: viewModel.preferences.trackpadPinchMode,
            probing: false
        )
        window = nil
    }
}
