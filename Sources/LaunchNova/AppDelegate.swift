import AppKit
import LaunchNovaCore

/// 应用生命周期总控：协调菜单栏、Dock、全部唤起触发器、启动台、整理布局、设置、首次引导与卸载器
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let preferences = PreferencesStore()
    private var library: AppLibrary!
    private var viewModel: LauncherViewModel!
    private var launcherController: LauncherWindowController!
    private var triggers: TriggerCoordinator!
    private var settingsController: SettingsWindowController!
    private var reorganizeController: ReorganizeWindowController!
    private var uninstallController: UninstallWindowController!
    private var permissionsController: PermissionsWindowController!
    private var onboardingController: OnboardingWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        library = AppLibrary(preferences: preferences)
        viewModel = LauncherViewModel(library: library, preferences: preferences)
        launcherController = LauncherWindowController(viewModel: viewModel)

        triggers = TriggerCoordinator(
            preferences: preferences,
            isLauncherVisible: { [weak self] in
                self?.launcherController?.isVisibleOnScreen ?? false
            },
            onToggle: { [weak self] in
                self?.launcherController?.toggle()
            },
            onGestureBegan: { [weak self] opening in
                self?.launcherController?.beginInteractiveGesture(opening: opening)
            },
            onGestureProgress: { [weak self] progress in
                self?.launcherController?.updateInteractiveGesture(progress: progress)
            },
            onGestureEnded: { [weak self] shouldStayOpen in
                self?.launcherController?.endInteractiveGesture(shouldStayOpen: shouldStayOpen)
            }
        )

        launcherController.onLocalGestureEvent = { [weak self] event in
            self?.triggers.systemKeyTap.processGestureNSEvent(event) ?? false
        }

        reorganizeController = ReorganizeWindowController(viewModel: viewModel)
        uninstallController = UninstallWindowController(viewModel: viewModel)
        permissionsController = PermissionsWindowController { [weak self] kind in
            guard let self else { return }
            if kind == .accessibility {
                self.triggers.applyAll()
            }
        }
        settingsController = SettingsWindowController(
            viewModel: viewModel,
            triggers: triggers,
            onSystemUIChanged: { [weak self] in
                self?.applySystemUISettings()
            },
            onOpenReorganize: { [weak self] in
                self?.openReorganize()
            }
        )

        // 注入 ViewModel 窗口级动作回调
        viewModel.onRequestOpenSettings = { [weak self] in
            self?.launcherController.hide()
            self?.settingsController.show(initialTab: nil)
        }
        viewModel.onRequestOpenSettingsTab = { [weak self] tab in
            self?.launcherController.hide()
            self?.settingsController.show(initialTab: tab)
        }
        viewModel.onRequestOpenReorganize = { [weak self] in
            self?.openReorganize()
        }
        viewModel.onRequestUninstall = { [weak self] app in
            self?.launcherController.hide()
            self?.uninstallController.show(for: app)
        }
        viewModel.onRequestOpenPermissions = { [weak self] kind in
            self?.permissionsController.show(focusing: kind)
        }

        applySystemUISettings()
        triggers.applyAll()
        ApplicationUpdater.shared.start()

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.library.bootstrap()
            self.viewModel.clampCurrentPage()

            if !self.preferences.hasCompletedOnboarding {
                let onboarding = OnboardingWindowController(
                    viewModel: self.viewModel,
                    triggers: self.triggers
                ) { [weak self] in
                    self?.onboardingController = nil
                    self?.launcherController.show()
                }
                self.onboardingController = onboarding
                onboarding.show()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSApp.presentationOptions = []
        triggers?.stopAll()
        library?.flushOnTerminate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        launcherController?.toggle()
        return true
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let openItem = NSMenuItem(title: L("menu.open"), action: #selector(openLauncher), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let recent = library?.topFrequentApps(limit: 8) ?? []
        if !recent.isEmpty {
            menu.addItem(.separator())
            for app in recent {
                let title = library.layout.displayName(for: app)
                let item = NSMenuItem(title: title, action: #selector(launchDockMenuApp(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = app
                menu.addItem(item)
            }
        }
        return menu
    }

    private func applySystemUISettings() {
        NSApp.setActivationPolicy(preferences.showDockIcon ? .regular : .accessory)
        setupStatusItem()
    }

    private func setupStatusItem() {
        guard preferences.showMenuBarIcon else {
            if let existing = statusItem {
                NSStatusBar.system.removeStatusItem(existing)
                statusItem = nil
            }
            return
        }
        guard statusItem == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let symbol = NSImage(systemSymbolName: "square.grid.3x3.fill", accessibilityDescription: L("app.name"))
            symbol?.isTemplate = true
            button.image = symbol
            button.action = #selector(handleStatusItemClick(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            toggleLauncher()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showStatusMenu()
        } else {
            toggleLauncher()
        }
    }

    private func showStatusMenu() {
        guard let item = statusItem else { return }
        let menu = NSMenu()
        menu.addItem(withTitle: L("menu.open"), action: #selector(openLauncher), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: L("menu.reorganize"), action: #selector(openReorganize), keyEquivalent: "")
        menu.addItem(withTitle: L("menu.import_export"), action: #selector(openDataSettings), keyEquivalent: "")
        menu.addItem(withTitle: L("menu.settings"), action: #selector(openSettings), keyEquivalent: ",")
        let checkItem = menu.addItem(withTitle: L("updates.check"), action: #selector(checkForUpdates), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: L("menu.quit"), action: #selector(quitApp), keyEquivalent: "q")
        for mi in menu.items {
            mi.target = self
        }
        menu.autoenablesItems = false
        checkItem.isEnabled = ApplicationUpdater.shared.canCheck
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc func toggleLauncher() {
        launcherController?.toggle()
    }

    @objc func openLauncher() {
        launcherController?.show()
    }

    @objc func openReorganize() {
        if launcherController?.isVisibleOnScreen == true {
            viewModel.dialog = .reorganize
        } else {
            reorganizeController?.show()
        }
    }

    @objc func openSettings() {
        launcherController?.hide()
        settingsController?.show(initialTab: nil)
    }

    @objc private func checkForUpdates() {
        launcherController?.hide()
        ApplicationUpdater.shared.check()
    }

    @objc func openDataSettings() {
        launcherController?.hide()
        settingsController?.show(initialTab: SettingsTab.data.rawValue)
    }

    @objc private func launchDockMenuApp(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? AppRecord else { return }
        library.recordAppLaunch(app)
        AppActions.launch(app)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
