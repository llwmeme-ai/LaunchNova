import AppKit
import SwiftUI
import LaunchNovaCore

/// 搜索和滚动网格按实际单元格定位右键事件，普通点击、拖动和滚轮仍由原视图处理。
struct ItemMenuOverlay: NSViewRepresentable {
    let item: LayoutItem
    let interaction: InteractionController

    func makeNSView(context: Context) -> MenuTarget { MenuTarget() }

    func updateNSView(_ view: MenuTarget, context: Context) {
        view.item = item
        view.interaction = interaction
    }

    final class MenuTarget: NSView {
        var item: LayoutItem?
        weak var interaction: InteractionController?

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent,
                  event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)),
                  interaction?.viewModel.dialog == nil, interaction?.viewModel.openFolderID == nil else { return nil }
            return super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) { rightMouseDown(with: event) }

        override func rightMouseDown(with event: NSEvent) {
            guard let item, let interaction else { return }
            let menu = ContextMenuBuilder.buildItemMenu(item: item, viewModel: interaction.viewModel,
                                                        windowController: interaction.windowController)
            interaction.presentContextMenu(menu, event: event, in: self)
        }
    }
}
