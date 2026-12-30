import AppKit
import CryptoKit
import LaunchNovaCore
import UniformTypeIdentifiers

/// 应用图标异步预渲染与二级缓存（内存 NSCache + 磁盘 PNG 缓存，优先自定义图标）
final class IconProvider: @unchecked Sendable {
    private let cacheDirectory: URL
    private let customIconsDirectory: URL
    private let memoryCache = NSCache<NSString, NSImage>()
    private let queue = DispatchQueue(label: "com.llw.LaunchNova.IconProvider", qos: .userInitiated, attributes: .concurrent)
    private let writeQueue: DispatchQueue
    private let systemIcon: (String) -> NSImage

    init(
        persistence: PersistenceStore,
        writeQueue: DispatchQueue = DispatchQueue(label: "com.llw.LaunchNova.IconWriter", qos: .utility),
        systemIcon: @escaping (String) -> NSImage = { NSWorkspace.shared.icon(forFile: $0) }
    ) {
        self.cacheDirectory = persistence.iconCacheDirectory
        self.customIconsDirectory = persistence.customIconsDirectory
        self.writeQueue = writeQueue
        self.systemIcon = systemIcon
        memoryCache.countLimit = 400
    }

    /// 将请求的像素尺寸统一量化为两档标准缓存规格（64px 迷你图 / 256px 大图标），
    /// 让主网格、展开文件夹、搜索页与拖拽浮层 100% 共享同一份内存缓存，杜绝打开文件夹瞬间重新解码卡顿
    static func quantizedPixelSize(for requested: Int) -> Int {
        requested <= 96 ? 64 : 256
    }

    /// 视图任务和内存缓存共用同一标识。旧请求完成时只能写入旧版本的键。
    func requestID(for app: AppRecord, customIconFile: String?, pixelSize: Int) -> String {
        let revision = app.iconSource?.revision ?? app.version ?? ""
        return "v2|\(app.path)|\(revision)|\(customIconFile ?? "")|\(Self.quantizedPixelSize(for: pixelSize))"
    }

    func cachedIcon(for app: AppRecord, customIconFile: String?, pixelSize: Int) -> NSImage? {
        let key = requestID(for: app, customIconFile: customIconFile, pixelSize: pixelSize)
        return memoryCache.object(forKey: key as NSString)
    }

    /// 同步获取或渲染图标（供离屏快照或快速兜底使用）
    func loadIconSync(for app: AppRecord, customIconFile: String?, pixelSize: Int = 256) -> NSImage {
        resolve(app, customIconFile: customIconFile, pixelSize: pixelSize).image
    }

    private typealias IconResult = (image: NSImage, temporary: Bool)

    private func resolve(
        _ app: AppRecord, customIconFile: String?, pixelSize: Int, retry: Bool = false
    ) -> IconResult {
        let stdSize = Self.quantizedPixelSize(for: pixelSize)
        let key = requestID(for: app, customIconFile: customIconFile, pixelSize: stdSize)
        if let hit = memoryCache.object(forKey: key as NSString) {
            return (hit, false)
        }

        // 优先自定义图标
        if let customFile = customIconFile, PersistenceStore.isValidIconName(customFile) {
            let url = customIconsDirectory.appendingPathComponent(customFile)
            if let img = NSImage(contentsOf: url) {
                let rendered = Self.renderSquareImage(from: img, pixelSize: stdSize)
                memoryCache.setObject(rendered, forKey: key as NSString)
                return (rendered, false)
            }
        }

        // 首次发现不完整的包时先等复制完成。非标准资源路径也可能有可用的访达图标，
        // 重试时允许显示，但不将尚未确认完整的结果写入缓存。
        guard app.iconSource?.isReady != false else {
            if retry, app.iconSource?.iconFile != nil {
                let image = Self.renderSquareImage(from: systemIcon(app.path), pixelSize: stdSize)
                if !Self.isPlaceholder(image, pixelSize: stdSize) { return (image, false) }
            }
            return (Self.references(for: stdSize)[0], true)
        }

        // v1.0.6 及以前的 PNG 可能是占位图。使用新键按需重建，保留自定义图标目录。
        let diskURL = cacheDirectory.appendingPathComponent(sha1Hex(key) + ".png")
        if FileManager.default.fileExists(atPath: diskURL.path),
           let diskImg = NSImage(contentsOf: diskURL) {
            diskImg.size = NSSize(width: CGFloat(stdSize) / 2.0, height: CGFloat(stdSize) / 2.0)
            memoryCache.setObject(diskImg, forKey: key as NSString)
            return (diskImg, false)
        }

        // 系统图标服务有时会比文件复制晚就绪。优先保留访达的外观，只在占位时读包内图标。
        let system = Self.renderSquareImage(from: systemIcon(app.path), pixelSize: stdSize)
        let rendered: NSImage
        if Self.isPlaceholder(system, pixelSize: stdSize) {
            guard let fallback = bundledIcon(for: app, pixelSize: stdSize),
                  !Self.isPlaceholder(fallback, pixelSize: stdSize) else { return (system, true) }
            rendered = fallback
        } else {
            rendered = system
        }

        memoryCache.setObject(rendered, forKey: key as NSString)
        // 升级后会批量生成 PNG，写入不应阻塞正在显示的图标请求。
        writeQueue.async {
            self.writePNG(rendered, to: diskURL)
        }
        return (rendered, false)
    }

    /// 只对仍在显示的临时图标重试。即便错过文件系统事件，也会重新检查这一个应用。
    @MainActor
    func loadIcon(
        for app: AppRecord, customIconFile: String?, pixelSize: Int,
        retryDelays: [Duration] = [.seconds(1), .seconds(3), .seconds(8), .seconds(20)],
        display: (NSImage) -> Void
    ) async {
        if let cached = cachedIcon(for: app, customIconFile: customIconFile, pixelSize: pixelSize) {
            if !Task.isCancelled { display(cached) }
            return
        }
        for attempt in 0...retryDelays.count {
            if attempt > 0 {
                do { try await Task.sleep(for: retryDelays[attempt - 1]) } catch { return }
            }
            guard !Task.isCancelled else { return }
            let result: IconResult = await withCheckedContinuation { continuation in
                queue.async {
                    let current = attempt == 0 ? app :
                        AppScanner.parseAppBundle(at: URL(fileURLWithPath: app.path)) ?? app
                    let result = self.resolve(current, customIconFile: customIconFile,
                                              pixelSize: pixelSize, retry: attempt > 0)
                    continuation.resume(returning: result)
                }
            }
            guard !Task.isCancelled else { return }
            if attempt == 0 || !result.temporary { display(result.image) }
            if !result.temporary { return }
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
        let rendered = Self.renderSquareImage(from: image, pixelSize: 512)
        let hash = sha1Hex(appID + "-\(Date().timeIntervalSince1970)")
        let fileName = "\(hash).png"
        let dest = customIconsDirectory.appendingPathComponent(fileName)
        try FileManager.default.createDirectory(at: customIconsDirectory, withIntermediateDirectories: true)
        writePNG(rendered, to: dest)
        memoryCache.removeAllObjects()
        return fileName
    }

    // MARK: - 内部渲染与缓存工具

    private func bundledIcon(for app: AppRecord, pixelSize: Int) -> NSImage? {
        guard let name = app.iconSource?.iconFile, PersistenceStore.isValidIconName(name),
              name.lowercased().hasSuffix(".icns") else { return nil }
        let root = URL(fileURLWithPath: app.path).resolvingSymlinksInPath()
        let file = root.appendingPathComponent("Contents/Resources/\(name)").resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path + "/"), let image = NSImage(contentsOf: file) else { return nil }
        return Self.renderSquareImage(from: image, pixelSize: pixelSize)
    }

    // 使用当前系统提供的通用图标作为参照，不依赖固定系统版本、颜色或 PNG 编码。
    private static let placeholders: (mini: [NSImage], large: [NSImage]) = {
        let workspace = NSWorkspace.shared
        var images = [workspace.icon(for: .applicationBundle), workspace.icon(for: .application)]
        // 旧版在 Info.plist 写入前还可能读到带斜杠的通用图。
        // 每个进程仅采样一次空包，精确匹配，保留带有应用自身图案的系统状态标记。
        let fm = FileManager.default
        let empty = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".app", isDirectory: true)
        if (try? fm.createDirectory(at: empty, withIntermediateDirectories: false)) != nil {
            defer { try? fm.removeItem(at: empty) }
            images.append(workspace.icon(forFile: empty.path))
            return renderReferences(images)
        }
        return renderReferences(images)
    }()

    private static func renderReferences(_ images: [NSImage]) -> (mini: [NSImage], large: [NSImage]) {
        (images.map { renderSquareImage(from: $0, pixelSize: 64) },
         images.map { renderSquareImage(from: $0, pixelSize: 256) })
    }

    private static func references(for size: Int) -> [NSImage] {
        size == 64 ? placeholders.mini : placeholders.large
    }

    private static func isPlaceholder(_ image: NSImage, pixelSize: Int) -> Bool {
        guard let rep = image.representations.first as? NSBitmapImageRep,
              let pixels = rep.bitmapData else { return true }
        let count = rep.bytesPerRow * rep.pixelsHigh
        for reference in references(for: pixelSize) {
            guard let sample = reference.representations.first as? NSBitmapImageRep,
                  sample.bytesPerRow * sample.pixelsHigh == count, let bytes = sample.bitmapData else { continue }
            if memcmp(pixels, bytes, count) == 0 { return true }
        }
        // 资源尚未解码完成时，绘制也可能得到全透明的位图。
        return !stride(from: 3, to: count, by: 4).contains { pixels[$0] != 0 }
    }

    private static func renderSquareImage(from source: NSImage, pixelSize: Int) -> NSImage {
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
