import AppKit
import CryptoKit
import LaunchNovaCore

/// 应用图标异步预渲染与二级缓存（内存 NSCache + 磁盘 PNG 缓存，优先自定义图标）
final class IconProvider: @unchecked Sendable {
    private let cacheDirectory: URL
    private let customIconsDirectory: URL
    private let memoryCache = NSCache<NSString, NSImage>()
    private let queue = DispatchQueue(label: "com.llw.LaunchNova.IconProvider", qos: .userInitiated, attributes: .concurrent)

    init(persistence: PersistenceStore) {
        self.cacheDirectory = persistence.iconCacheDirectory
        self.customIconsDirectory = persistence.customIconsDirectory
        memoryCache.countLimit = 400
    }

    /// 将请求的像素尺寸统一量化为两档标准缓存规格（64px 迷你图 / 256px 大图标），
    /// 让主网格、展开文件夹、搜索页与拖拽浮层 100% 共享同一份内存缓存，杜绝打开文件夹瞬间重新解码卡顿
    static func quantizedPixelSize(for requested: Int) -> Int {
        requested <= 96 ? 64 : 256
    }

    /// 优先从内存缓存快速返回图标；未命中时返回 nil 并可配合 async 接口加载
    func cachedIcon(for app: AppRecord, customIconFile: String?, pixelSize: Int) -> NSImage? {
        let stdSize = Self.quantizedPixelSize(for: pixelSize)
        let key = cacheKey(path: app.path, customIconFile: customIconFile, pixelSize: stdSize)
        return memoryCache.object(forKey: key as NSString)
    }

    /// 同步获取或渲染图标（供离屏快照或快速兜底使用）
    func loadIconSync(for app: AppRecord, customIconFile: String?, pixelSize: Int = 256) -> NSImage {
        let stdSize = Self.quantizedPixelSize(for: pixelSize)
        let key = cacheKey(path: app.path, customIconFile: customIconFile, pixelSize: stdSize)
        if let hit = memoryCache.object(forKey: key as NSString) {
            return hit
        }

        // 1. 优先自定义图标
        if let customFile = customIconFile, PersistenceStore.isValidIconName(customFile) {
            let url = customIconsDirectory.appendingPathComponent(customFile)
            if let img = NSImage(contentsOf: url) {
                let rendered = renderSquareImage(from: img, pixelSize: stdSize)
                memoryCache.setObject(rendered, forKey: key as NSString)
                return rendered
            }
        }

        // 2. 尝试读取磁盘缓存
        let diskURL = diskCacheURL(for: app.path, pixelSize: stdSize)
        if FileManager.default.fileExists(atPath: diskURL.path),
           let diskImg = NSImage(contentsOf: diskURL) {
            diskImg.size = NSSize(width: CGFloat(stdSize) / 2.0, height: CGFloat(stdSize) / 2.0)
            memoryCache.setObject(diskImg, forKey: key as NSString)
            return diskImg
        }

        // 3. 从系统读取应用图标并渲染到目标像素尺寸
        let rawIcon = NSWorkspace.shared.icon(forFile: app.path)
        let rendered = renderSquareImage(from: rawIcon, pixelSize: stdSize)
        memoryCache.setObject(rendered, forKey: key as NSString)

        // 异步落盘缓存，不阻塞调用方
        queue.async(flags: .barrier) {
            self.writePNG(rendered, to: diskURL)
        }

        return rendered
    }

    /// 异步加载图标
    func loadIcon(for app: AppRecord, customIconFile: String?, pixelSize: Int = 256) async -> NSImage {
        let stdSize = Self.quantizedPixelSize(for: pixelSize)
        if let cached = cachedIcon(for: app, customIconFile: customIconFile, pixelSize: stdSize) {
            return cached
        }
        return await withCheckedContinuation { continuation in
            queue.async {
                let img = self.loadIconSync(for: app, customIconFile: customIconFile, pixelSize: stdSize)
                continuation.resume(returning: img)
            }
        }
    }

    /// 后台预热全部应用的大图标到内存缓存（首次展开任意文件夹第 0 帧直接命中，零闪烁零卡顿）
    func prewarm(apps: [AppRecord], customizations: [String: AppCustomization]) {
        queue.async {
            for app in apps {
                let customFile = customizations[app.id]?.customIconFile
                _ = self.loadIconSync(for: app, customIconFile: customFile, pixelSize: 256)
            }
        }
    }

    /// 清空指定应用的内存缓存（更换自定义图标后调用）
    func invalidate(appPath: String) {
        memoryCache.removeAllObjects()
    }

    /// 将用户选择的图片裁剪缩放并保存到 CustomIcons 目录，返回相对文件名
    func saveCustomIcon(from sourceURL: URL, for appID: String) throws -> String {
        guard let image = NSImage(contentsOf: sourceURL) else {
            throw NSError(domain: "LaunchNova.IconProvider", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法读取所选图片文件"])
        }
        let rendered = renderSquareImage(from: image, pixelSize: 512)
        let hash = sha1Hex(appID + "-\(Date().timeIntervalSince1970)")
        let fileName = "\(hash).png"
        let dest = customIconsDirectory.appendingPathComponent(fileName)
        try FileManager.default.createDirectory(at: customIconsDirectory, withIntermediateDirectories: true)
        writePNG(rendered, to: dest)
        memoryCache.removeAllObjects()
        return fileName
    }

    // MARK: - 内部渲染与缓存工具

    private func cacheKey(path: String, customIconFile: String?, pixelSize: Int) -> String {
        "\(path)|\(customIconFile ?? "")|\(pixelSize)"
    }

    private func diskCacheURL(for path: String, pixelSize: Int) -> URL {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let hash = sha1Hex("\(path)|\(Int(mtime))|\(pixelSize)")
        return cacheDirectory.appendingPathComponent("\(hash).png")
    }

    private func renderSquareImage(from source: NSImage, pixelSize: Int) -> NSImage {
        let px = max(32, pixelSize)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: px,
            pixelsHigh: px,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return source
        }
        rep.size = NSSize(width: CGFloat(px) / 2.0, height: CGFloat(px) / 2.0)

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            source.draw(
                in: NSRect(x: 0, y: 0, width: rep.size.width, height: rep.size.height),
                from: .zero,
                operation: .copy,
                fraction: 1.0
            )
        }
        NSGraphicsContext.restoreGraphicsState()

        let out = NSImage(size: rep.size)
        out.addRepresentation(rep)
        return out
    }

    private func writePNG(_ image: NSImage, to url: URL) {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:]) else {
            return
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    private func sha1Hex(_ text: String) -> String {
        let digest = Insecure.SHA1.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
