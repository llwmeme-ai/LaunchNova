import SwiftUI
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import LaunchNovaCore

/// 每次生成壁纸时只采样一次，避免悬停、翻页和文件夹动画反复读取像素。
struct RenderedWallpaper {
    let image: CGImage
    private let minimumBrightness: Double

    init(image: CGImage) {
        self.image = image
        let side = 24
        var samples = [UInt8](repeating: 0, count: side * side)
        samples.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: side, height: side,
                                    bitsPerComponent: 8, bytesPerRow: side,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.interpolationQuality = .high
            context?.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        minimumBrightness = Double(samples.min() ?? 0) / 255
    }

    /// 整幅壁纸压暗后仍然偏亮时改用深色字，明暗混合时使用带阴影的白字。
    func needsDarkLabels(dimAmount: Double) -> Bool {
        minimumBrightness * (1 - dimAmount) >= 0.56
    }
}

/// 壁纸高斯模糊渲染缓存：按 (路径, 模糊半径) 缓存 CGImage，避免重复做 CoreImage 卷积
@MainActor
final class WallpaperBlurCache {
    static let shared = WallpaperBlurCache()

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var cache: [String: RenderedWallpaper] = [:]

    /// 读取并模糊化指定屏幕的桌面壁纸；若是动态壁纸或目录等无法直接读取，返回 nil 以便回退到系统毛玻璃
    func blurredWallpaper(for screen: NSScreen?, customPath: String?, blurRadius: Double) -> RenderedWallpaper? {
        let imageURL: URL?
        if let customPath, !customPath.isEmpty {
            imageURL = URL(fileURLWithPath: customPath)
        } else if let targetScreen = screen ?? NSScreen.main {
            imageURL = NSWorkspace.shared.desktopImageURL(for: targetScreen)
        } else {
            imageURL = nil
        }

        guard let url = imageURL else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
            return nil
        }

        let quantizedRadius = Int(blurRadius.rounded())
        let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let key = "\(url.path)|\(modified?.timeIntervalSince1970 ?? 0)|\(quantizedRadius)"
        if let cached = cache[key] {
            return cached
        }

        guard let nsImage = NSImage(contentsOf: url),
              let cgSource = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }

        // 先按最大边 1280 降采样再做高斯模糊，画质柔和且速度极快（<15ms）
        let maxDim: CGFloat = 1280
        let srcW = CGFloat(cgSource.width)
        let srcH = CGFloat(cgSource.height)
        let scale = min(1.0, maxDim / max(srcW, srcH, 1))

        var ciImage = CIImage(cgImage: cgSource)
        if scale < 1.0 {
            ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        let targetExtent = ciImage.extent

        let outputCI: CIImage
        if blurRadius > 0.5 {
            let scaledRadius = Float(blurRadius * Double(scale) * 0.85)
            let filter = CIFilter.gaussianBlur()
            filter.inputImage = ciImage.clampedToExtent()
            filter.radius = max(1, scaledRadius)
            outputCI = (filter.outputImage ?? ciImage).cropped(to: targetExtent)
        } else {
            outputCI = ciImage
        }

        guard let rendered = ciContext.createCGImage(outputCI, from: targetExtent) else {
            return nil
        }

        if cache.count >= 8 {
            cache.removeAll()
        }
        let wallpaper = RenderedWallpaper(image: rendered)
        cache[key] = wallpaper
        return wallpaper
    }
}

/// AppKit 原生全屏毛玻璃背景桥接（用于 vibrancy 及壁纸读取失败时的优雅回退）
struct VibrancyBackgroundView: NSViewRepresentable {
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.state = .active
    }
}

/// 启动台统一背景层：遵循 Equatable 隔离重绘，确保打开/关闭文件夹时背景图层纹丝不动、零抖动
struct BackgroundView: View, Equatable {
    let style: LaunchNovaCore.BackgroundStyle
    let wallpaper: RenderedWallpaper?
    let dimAmount: Double
    let isSnapshotMode: Bool

    static func == (lhs: BackgroundView, rhs: BackgroundView) -> Bool {
        lhs.style == rhs.style
            && lhs.wallpaper?.image === rhs.wallpaper?.image
            && lhs.dimAmount == rhs.dimAmount
            && lhs.isSnapshotMode == rhs.isSnapshotMode
    }

    var body: some View {
        ZStack {
            switch style {
            case .blurredWallpaper, .customImage:
                if let cgImage = wallpaper?.image {
                    Image(decorative: cgImage, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    fallbackSurface
                }
                Color.black.opacity(dimAmount)

            case .liquidGlass:
                fallbackSurface
                DesignSystem.Palette.windowGradient.opacity(0.32)
                Color.black.opacity(dimAmount * 0.7)

            case .vibrancy:
                fallbackSurface
                Color.black.opacity(dimAmount * 0.6)

            case .solid:
                DesignSystem.Palette.slate
                Color.black.opacity(dimAmount)
            }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var fallbackSurface: some View {
        if isSnapshotMode {
            snapshotAmbientBackdrop
        } else {
            VibrancyBackgroundView(material: .fullScreenUI)
        }
    }

    /// 离屏渲染且系统桌面为动态壁纸时的克制中性柔和暗底
    private var snapshotAmbientBackdrop: some View {
        LinearGradient(
            colors: [
                Color(red: 0.11, green: 0.14, blue: 0.20),
                Color(red: 0.08, green: 0.10, blue: 0.15),
                Color(red: 0.09, green: 0.11, blue: 0.16)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
