import AppKit
import SwiftUI
import LaunchNovaCore

/// 分页模式按下时提前布局。只有完成点击后才显示、接收事件和暴露辅助功能。
struct FolderOverlay: View {
    let viewModel: LauncherViewModel
    let interaction: InteractionController
    let size: CGSize

    var body: some View {
        if let id = viewModel.folderForPresentation,
           let folder = viewModel.preferences.sortMode == .custom
                ? viewModel.library.layout.folder(withID: id)
                : viewModel.displayedFolder(withID: id) {
            let open = viewModel.openFolderID == id
            FolderAnimationHost(folder: folder, viewModel: viewModel, interaction: interaction,
                                containerSize: size, expanded: viewModel.isFolderExpanded)
                .frame(width: size.width, height: size.height)
                .allowsHitTesting(open)
                .accessibilityHidden(!open)
                .onChange(of: open, initial: true) { _, selected in
                    guard selected, !viewModel.isFolderExpanded else { return }
                    DispatchQueue.main.async { viewModel.expandFolderIfCurrent(id) }
                }
                .id(id)
        }
    }
}

/// 文件夹中的视图保持真实尺寸和原有坐标系。只对外层做位移、缩放和透明度合成。
struct FolderAnimationHost: NSViewRepresentable {
    let folder: Folder
    let viewModel: LauncherViewModel
    let interaction: InteractionController
    let containerSize: CGSize
    let expanded: Bool

    private var content: OpenFolderView {
        OpenFolderView(folder: folder, viewModel: viewModel, interaction: interaction, containerSize: containerSize)
    }

    func makeNSView(context: Context) -> Surface {
        Surface(content)
    }

    func updateNSView(_ surface: Surface, context: Context) {
        let root = surface.host.rootView
        if root.folder != folder || root.containerSize != containerSize {
            surface.host.rootView = content
        }
        surface.present(expanded, size: containerSize, origin: viewModel.openFolderOrigin,
                        speed: viewModel.preferences.animationSpeed)
    }

    /// 根据实际图层锚点计算变换，使面板中心精确落在图标中心。与原版相同，收起时缩至 18%。
    static func collapsedTransform(size: CGSize, origin: CGPoint?, anchor: CGPoint) -> CGAffineTransform {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let p = origin ?? center
        let scale: CGFloat = 0.18
        let x = p.x - center.x + (0.5 - anchor.x) * size.width * (1 - scale)
        let y = p.y - center.y + (0.5 - anchor.y) * size.height * (1 - scale)
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: x, ty: y)
    }

    final class Surface: NSView {
        let host: NSHostingView<OpenFolderView>
        private var lastExpanded: Bool?
        override var isFlipped: Bool { true }

        init(_ content: OpenFolderView) {
            host = NSHostingView(rootView: content)
            super.init(frame: NSRect(origin: .zero, size: content.containerSize))
            wantsLayer = true
            host.sizingOptions = []
            host.wantsLayer = true
            host.frame = bounds
            host.autoresizingMask = [.width, .height]
            addSubview(host)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard host.rootView.viewModel.openFolderID == host.rootView.folder.id else { return nil }
            return super.hitTest(point)
        }

        func present(_ expanded: Bool, size: CGSize, origin: CGPoint?, speed: Double) {
            guard let layer = self.layer, lastExpanded != expanded else { return }
            // 极快的点击可能合并按下和松手更新，首次挂载也需从折叠态展开。
            let animate = lastExpanded != nil || expanded
            lastExpanded = expanded
            let transform = FolderAnimationHost.collapsedTransform(size: size, origin: origin, anchor: layer.anchorPoint)
            let small = CATransform3DMakeAffineTransform(transform)
            // 首次展开时 AppKit 可能尚未提交折叠帧。提前关闭则从正在显示的位置返回。
            let shown = layer.presentation() ?? layer
            let oldTransform = expanded ? small : shown.sublayerTransform
            let oldOpacity: Float = expanded ? 0 : shown.opacity
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.sublayerTransform = expanded ? CATransform3DIdentity : small
            layer.opacity = expanded ? 1 : 0
            if animate {
                host.layer?.rasterizationScale = window?.backingScaleFactor ?? 2
                host.layer?.shouldRasterize = true
                CATransaction.setCompletionBlock { [weak self] in
                    Task { @MainActor in
                        guard let self, self.lastExpanded == expanded else { return }
                        self.host.layer?.shouldRasterize = false
                    }
                }
                let limit = window?.screen?.maximumFramesPerSecond ?? 60
                let fps = Float(limit > 0 ? limit : 60)
                // 由原 SwiftUI 弹簧的响应时间和阻尼比换算单位质量下的刚度、阻尼。
                let omega = 2 * Double.pi / (expanded ? 0.30 : 0.23)
                func spring(_ key: String, from: Any, to: Any) {
                    let anim = CASpringAnimation(keyPath: key)
                    anim.fromValue = from
                    anim.toValue = to
                    anim.mass = 1
                    anim.stiffness = omega * omega
                    anim.damping = 2 * omega * (expanded ? 0.86 : 0.90)
                    anim.duration = anim.settlingDuration
                    anim.speed = Float(min(2, max(0.5, speed)))
                    anim.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, fps), maximum: fps, preferred: fps)
                    layer.add(anim, forKey: "folder." + key)
                }
                spring("sublayerTransform", from: NSValue(caTransform3D: oldTransform), to: NSValue(caTransform3D: layer.sublayerTransform))
                spring("opacity", from: oldOpacity, to: layer.opacity)
            }
            CATransaction.commit()
        }
    }
}
