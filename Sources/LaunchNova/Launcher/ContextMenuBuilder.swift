import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LaunchNovaCore

/// 菜单回调包装器，避免使用散落 Objective-C selector
@MainActor
private final class MenuActionProxy: NSObject {
    private let handler: @MainActor () -> Void

    init(_ handler: @escaping @MainActor () -> Void) {
        self.handler = handler
    }

    @objc func invoke(_ sender: Any?) {
        handler()
    }
}

/// 启动台原生右键上下文菜单构建器（应用 / 文件夹 / 多选 / 空白处）
@MainActor
enum ContextMenuBuilder {

    /// 低饱和高级文件夹色调预设
    static let folderColorPresets: [(name: String, hex: String?)] = [
        ("默认通透", nil),
        ("石墨灰", "#64748B"),
        ("静谧蓝", "#3B82F6"),
        ("松石青", "#14B8A6"),
        ("苔藓绿", "#22C55E"),
        ("暖琥珀", "#D97706"),
        ("暮光紫", "#8B5CF6")
    ]

    // MARK: - 单个条目菜单

    static func buildItemMenu(
        item: LayoutItem,
        viewModel: LauncherViewModel,
        windowController: LauncherWindowController?
    ) -> NSMenu {
        switch item {
        case .app(let appID):
            return buildAppMenu(appID: appID, viewModel: viewModel, windowController: windowController)
        case .folder(let folder):
            return buildFolderMenu(folder: folder, viewModel: viewModel, windowController: windowController)
        }
    }

    static func buildAppMenu(
        appID: String,
        viewModel: LauncherViewModel,
        windowController: LauncherWindowController?
    ) -> NSMenu {
        let menu = NSMenu()
        guard let app = viewModel.library.appsByID[appID] else { return menu }

        addItem(to: menu, title: L("context.open")) {
            viewModel.launchApp(app)
        }
        addItem(to: menu, title: L("context.show_in_finder")) {
            viewModel.onRequestDismiss?()
            AppActions.showInFinder(app)
        }
        addItem(to: menu, title: L("context.get_info")) {
            viewModel.onRequestDismiss?()
            AppActions.showGetInfo(app)
        }
        addItem(to: menu, title: L("context.add_to_dock")) {
            confirmAndAddToDock(app: app, windowController: windowController)
        }

        menu.addItem(.separator())

        if viewModel.library.showsNewBadge(appID) {
            addItem(to: menu, title: L("context.clear_new_badge")) {
                viewModel.library.clearNewBadges([appID])
            }
        }
        addFolderDestinations(to: menu, appID: appID, viewModel: viewModel)
        addItem(to: menu, title: L("context.rename")) {
            viewModel.dialog = .rename(.app(app.id), viewModel.library.layout.displayName(for: app))
        }
        addItem(to: menu, title: L("context.change_icon")) {
            promptChangeIcon(app: app, viewModel: viewModel, windowController: windowController)
        }
        if viewModel.library.layout.customizations[app.id]?.customIconFile != nil {
            addItem(to: menu, title: L("context.restore_icon")) {
                let updated = LayoutEngine.setCustomIcon(viewModel.library.layout, appID: app.id, iconFile: nil)
                viewModel.applyLayoutChange(updated)
                viewModel.library.iconProvider.invalidate(appPath: app.path)
            }
        }

        let hidden = viewModel.library.layout.isAppHidden(appID)
        addItem(to: menu, title: L(hidden ? "context.unhide" : "context.hide")) {
            let updated = LayoutEngine.setHidden(
                viewModel.library.layout,
                appIDs: [app.id],
                hidden: !hidden,
                capacity: viewModel.preferences.pageCapacity
            )
            viewModel.applyLayoutChange(updated)
        }

        if viewModel.library.isRunning(app) {
            menu.addItem(.separator())
            addItem(to: menu, title: L("context.quit_app")) {
                AppActions.terminate(app)
            }
            addItem(to: menu, title: L("context.force_quit_app")) {
                confirmForceQuit(app: app, windowController: windowController)
            }
        }

        if !app.isSystemApp {
            menu.addItem(.separator())
            addItem(to: menu, title: L("context.uninstall")) {
                viewModel.onRequestUninstall?(app)
            }
        }

        return menu
    }

    /// 菜单跟随可见排序。用稳定 ID 定位目标，同名文件夹额外显示页码和位置。
    private static func addFolderDestinations(to menu: NSMenu, appID: String, viewModel: LauncherViewModel) {
        guard !viewModel.library.layout.isAppHidden(appID) else { return }
        let destinations = NSMenu()
        let pages = viewModel.displayPages
        let groups = Dictionary(grouping: pages.joined().compactMap(\.folderValue), by: \.name)
        for (page, items) in pages.enumerated() {
            for (index, item) in items.enumerated() {
                guard let folder = item.folderValue, !folder.appIDs.contains(appID) else { continue }
                let title = groups[folder.name]?.count == 1 ? folder.name :
                    L("context.folder_position", folder.name, page + 1, index + 1)
                let option = addItem(to: destinations, title: title) {
                    viewModel.moveApp(appID, toFolder: folder.id)
                }
                option.image = tintSwatch(folder.colorHex)
            }
        }
        guard !destinations.items.isEmpty else { return }
        let parent = NSMenuItem(title: L("context.move_to_folder"), action: nil, keyEquivalent: "")
        parent.submenu = destinations
        menu.addItem(parent)
    }

    private static func tintSwatch(_ hex: String?) -> NSImage? {
        guard let color = Color(hex: hex) else {
            return NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        }
        let fill = NSColor(color)
        return NSImage(size: NSSize(width: 16, height: 16), flipped: false) { bounds in
            fill.setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }

    // MARK: - 文件夹菜单

    static func buildFolderMenu(
        folder: Folder,
        viewModel: LauncherViewModel,
        windowController: LauncherWindowController?
    ) -> NSMenu {
        let menu = NSMenu()

        addItem(to: menu, title: L("context.rename")) {
            viewModel.dialog = .rename(.folder(folder), folder.name)
        }

        // 文件夹色调子菜单
        let colorMenu = NSMenu()
        for preset in folderColorPresets {
            let item = addItem(to: colorMenu, title: preset.name) {
                let updated = LayoutEngine.setFolderColor(viewModel.library.layout, folderID: folder.id, colorHex: preset.hex)
                viewModel.applyLayoutChange(updated)
            }
            item.image = tintSwatch(preset.hex)
            if folder.colorHex == preset.hex {
                item.state = .on
            }
        }
        let colorParent = NSMenuItem(title: L("context.folder_color"), action: nil, keyEquivalent: "")
        colorParent.submenu = colorMenu
        menu.addItem(colorParent)
        if folder.appIDs.contains(where: viewModel.library.showsNewBadge) {
            addItem(to: menu, title: L("context.clear_folder_badges")) {
                viewModel.library.clearFolderBadges(folder.id)
            }
        }

        menu.addItem(.separator())

        addItem(to: menu, title: L("context.ungroup")) {
            let updated = LayoutEngine.ungroup(
                viewModel.library.layout,
                folderID: folder.id,
                capacity: viewModel.preferences.pageCapacity
            )
            viewModel.applyLayoutChange(updated)
        }

        return menu
    }

    // MARK: - 多选批量菜单

    static func buildMultiSelectionMenu(
        itemIDs: [String],
        viewModel: LauncherViewModel,
        windowController: LauncherWindowController?
    ) -> NSMenu {
        let menu = NSMenu()

        addItem(to: menu, title: L("context.merge_new_folder")) {
            let updated = LayoutEngine.mergeIntoNewFolder(
                viewModel.library.layout,
                itemIDs: itemIDs,
                name: L("launcher.untitled_folder"),
                capacity: viewModel.preferences.pageCapacity
            )
            viewModel.applyLayoutChange(updated)
            viewModel.selectedItemIDs.removeAll()
        }

        let moveMenu = NSMenu()
        for p in 0..<viewModel.pageCount {
            addItem(to: moveMenu, title: "第 \(p + 1) 页") {
                let updated = LayoutEngine.move(
                    viewModel.library.layout,
                    ids: itemIDs,
                    toPage: p,
                    index: viewModel.preferences.pageCapacity,
                    capacity: viewModel.preferences.pageCapacity,
                    isVisibleIndex: true
                )
                viewModel.applyLayoutChange(updated)
                viewModel.selectedItemIDs.removeAll()
                viewModel.goToPage(p)
            }
        }
        addItem(to: moveMenu, title: "新建页面") {
            let targetPage = viewModel.pageCount
            let updated = LayoutEngine.move(
                viewModel.library.layout,
                ids: itemIDs,
                toPage: targetPage,
                index: 0,
                capacity: viewModel.preferences.pageCapacity,
                isVisibleIndex: true
            )
            viewModel.applyLayoutChange(updated)
            viewModel.selectedItemIDs.removeAll()
            viewModel.goToPage(targetPage)
        }
        let moveParent = NSMenuItem(title: L("context.move_to_page"), action: nil, keyEquivalent: "")
        moveParent.submenu = moveMenu
        menu.addItem(moveParent)

        menu.addItem(.separator())

        addItem(to: menu, title: "\(L("context.hide")) (\(itemIDs.count))") {
            var allAppIDs: [String] = []
            for page in viewModel.library.layout.pages {
                for item in page where itemIDs.contains(item.id) {
                    allAppIDs.append(contentsOf: item.containedAppIDs)
                }
            }
            let updated = LayoutEngine.setHidden(
                viewModel.library.layout,
                appIDs: allAppIDs,
                hidden: true,
                capacity: viewModel.preferences.pageCapacity
            )
            viewModel.applyLayoutChange(updated)
            viewModel.selectedItemIDs.removeAll()
        }

        return menu
    }

    // MARK: - 空白处菜单

    static func buildEmptyAreaMenu(
        viewModel: LauncherViewModel,
        windowController: LauncherWindowController?
    ) -> NSMenu {
        let menu = NSMenu()

        // 排序方式子菜单
        let sortMenu = NSMenu()
        let sortTitles: [(SortMode, String)] = [
            (.custom, L("sort.custom")),
            (.name, L("sort.name")),
            (.dateAdded, L("sort.date_added")),
            (.lastUsed, L("sort.last_used")),
            (.useCount, L("sort.use_count")),
            (.category, L("sort.category"))
        ]
        for (mode, title) in sortTitles {
            let mi = addItem(to: sortMenu, title: title) {
                viewModel.preferences.sortMode = mode
            }
            if viewModel.preferences.sortMode == mode { mi.state = .on }
        }
        let sortParent = NSMenuItem(title: "排序方式", action: nil, keyEquivalent: "")
        sortParent.submenu = sortMenu
        menu.addItem(sortParent)

        addItem(to: menu, title: L("menu.reorganize")) {
            viewModel.onRequestOpenReorganize?()
        }
        addItem(to: menu, title: viewModel.isEditMode ? "退出编辑模式" : L("context.edit_mode")) {
            withAnimation(DesignSystem.Motion.quick) {
                viewModel.isEditMode.toggle()
            }
        }
        if viewModel.canUndo {
            addItem(to: menu, title: L("common.undo")) { viewModel.undo() }
        }

        menu.addItem(.separator())

        addItem(to: menu, title: L("context.hidden_apps")) {
            viewModel.onRequestOpenSettingsTab?("apps")
        }
        addItem(to: menu, title: L("menu.settings")) {
            viewModel.onRequestOpenSettings?()
        }

        return menu
    }

    // MARK: - 弹窗辅助

    @discardableResult
    private static func addItem(to menu: NSMenu, title: String, action: @escaping @MainActor () -> Void) -> NSMenuItem {
        let proxy = MenuActionProxy(action)
        let item = NSMenuItem(title: title, action: #selector(MenuActionProxy.invoke(_:)), keyEquivalent: "")
        item.target = proxy
        item.representedObject = proxy // 绑定生命周期与菜单项同步
        menu.addItem(item)
        return item
    }

    private static func promptChangeIcon(
        app: AppRecord,
        viewModel: LauncherViewModel,
        windowController: LauncherWindowController?
    ) {
        windowController?.beginModalPresentation()
        defer { windowController?.endModalPresentation() }

        let panel = NSOpenPanel()
        panel.title = "选择自定义图标图片"
        panel.allowedContentTypes = [.png, .jpeg, .icns, .tiff, .heic]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        if panel.runModal() == .OK, let url = panel.url {
            do {
                let fileName = try viewModel.library.iconProvider.saveCustomIcon(from: url, for: app.id)
                let updated = LayoutEngine.setCustomIcon(viewModel.library.layout, appID: app.id, iconFile: fileName)
                viewModel.applyLayoutChange(updated)
            } catch {
                viewModel.showToast("更换图标失败：\(error.localizedDescription)")
            }
        }
    }

    private static func confirmAndAddToDock(app: AppRecord, windowController: LauncherWindowController?) {
        windowController?.beginModalPresentation()
        defer { windowController?.endModalPresentation() }

        let alert = NSAlert()
        alert.messageText = "添加到程序坞"
        alert.informativeText = "将“\(app.name)”添加到系统程序坞需要重启一次程序坞，是否继续？"
        alert.addButton(withTitle: L("common.confirm"))
        alert.addButton(withTitle: L("common.cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            AppActions.addToDock(app)
        }
    }

    private static func confirmForceQuit(app: AppRecord, windowController: LauncherWindowController?) {
        windowController?.beginModalPresentation()
        defer { windowController?.endModalPresentation() }

        let alert = NSAlert()
        alert.messageText = "确定强制退出“\(app.name)”？"
        alert.informativeText = "强制退出可能会导致该应用中未保存的更改丢失。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: L("context.force_quit_app"))
        alert.addButton(withTitle: L("common.cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            AppActions.forceTerminate(app)
        }
    }
}
