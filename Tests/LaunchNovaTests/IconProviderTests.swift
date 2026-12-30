import AppKit
import CryptoKit
import UniformTypeIdentifiers
import XCTest
import LaunchNovaCore
@testable import LaunchNova

/// 只在临时目录中模拟应用分步写入、原地升级和旧版缓存。
final class IconProviderTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var bundle: URL { root.appendingPathComponent("Sample.app") }
    private var contents: URL { bundle.appendingPathComponent("Contents") }
    private var artwork: URL { contents.appendingPathComponent("Resources/Test.icns") }
    private var fixture: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/AppIcon.icns")
    }
    private lazy var store = PersistenceStore(baseDirectory: root.appendingPathComponent("Data"))
    private let writes = DispatchQueue(label: "LaunchNovaTests.IconWriter")

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: artwork.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        writes.sync {}
        try FileManager.default.removeItem(at: root)
    }

    private func writeInfo(icon: String? = nil, executable: String? = nil) throws {
        var info = ["CFBundleIdentifier": "test.LaunchNova.Sample", "CFBundleVersion": "1"]
        info["CFBundleIconFile"] = icon
        info["CFBundleExecutable"] = executable
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
    }

    private func scan() throws -> AppRecord {
        try XCTUnwrap(AppScanner.scan(directories: [root.path]).first)
    }

    private func png(_ image: NSImage) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    func testUpgradeIgnoresOldPlaceholderAtBothSizes() throws {
        try writeInfo(icon: "Test.icns")
        try FileManager.default.copyItem(at: fixture, to: artwork)
        let app = try scan()
        let attrs = try FileManager.default.attributesOfItem(atPath: app.path)
        let date = try XCTUnwrap(attrs[.modificationDate] as? Date)
        let generic = NSWorkspace.shared.icon(for: .applicationBundle)
        let provider = IconProvider(persistence: store, writeQueue: writes) { _ in generic }
        let reference = try XCTUnwrap(NSImage(contentsOf: fixture))
        let controlStore = PersistenceStore(baseDirectory: root.appendingPathComponent("Control"))
        let control = IconProvider(persistence: controlStore, writeQueue: writes) { _ in reference }

        for size in [64, 256] {
            let legacy = "\(app.path)|\(Int(date.timeIntervalSince1970))|\(size)"
            let name = Insecure.SHA1.hash(data: Data(legacy.utf8)).map { String(format: "%02x", $0) }.joined()
            try png(generic).write(to: store.iconCacheDirectory.appendingPathComponent(name + ".png"))
            let restored = provider.loadIconSync(for: app, customIconFile: nil, pixelSize: size)
            let expected = control.loadIconSync(for: app, customIconFile: nil, pixelSize: size)
            XCTAssertEqual(try png(restored), try png(expected))
            XCTAssertNotNil(provider.cachedIcon(for: app, customIconFile: nil, pixelSize: size))
            writes.sync {}
            let restarted = IconProvider(persistence: store, writeQueue: writes) { _ in
                XCTFail("重启后应该命中新版磁盘缓存")
                return generic
            }
            let saved = restarted.loadIconSync(for: app, customIconFile: nil, pixelSize: size)
            XCTAssertEqual(try png(saved), try png(expected))
        }
    }

    @MainActor
    func testVisibleIconRecoversDuringCopyWithoutAnotherDirectoryEvent() async throws {
        let empty = try scan()
        XCTAssertEqual(empty.iconSource?.isReady, false)
        try writeInfo(icon: "Test", executable: "Sample")
        let noBinary = try scan()
        XCTAssertEqual(noBinary.iconSource?.isReady, false)
        let bin = contents.appendingPathComponent("MacOS")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try Data("Sample".utf8).write(to: bin.appendingPathComponent("Sample"))
        let partial = try scan()
        XCTAssertEqual(partial.iconSource?.isReady, false)
        let generic = NSWorkspace.shared.icon(for: .applicationBundle)
        var reads = 0
        let provider = IconProvider(persistence: store, writeQueue: writes) { _ in reads += 1; return generic }
        var images: [NSImage] = []
        await provider.loadIcon(for: partial, customIconFile: nil, pixelSize: 256, retryDelays: [.milliseconds(10)]) { image in
            images.append(image)
            if images.count == 1 {
                XCTAssertEqual(reads, 0)
                XCTAssertNil(provider.cachedIcon(for: partial, customIconFile: nil, pixelSize: 256))
                do {
                    try FileManager.default.copyItem(at: fixture, to: artwork)
                } catch {
                    XCTFail("无法补齐测试图标 \(error)")
                }
            }
        }
        let complete = try scan()
        XCTAssertEqual(complete.id, partial.id)
        XCTAssertEqual(complete.iconSource?.isReady, true)
        XCTAssertNotEqual(complete.iconSource, partial.iconSource)
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(images.count, 2)
        XCTAssertNotEqual(try png(XCTUnwrap(images.first)), try png(XCTUnwrap(images.last)))
        XCTAssertNotNil(provider.cachedIcon(for: complete, customIconFile: nil, pixelSize: 256))
    }

    @MainActor
    func testNonstandardArtworkCanStillDisplayFinderIcon() async throws {
        try writeInfo(icon: "Other")
        let app = try scan()
        let real = try XCTUnwrap(NSImage(contentsOf: fixture))
        let provider = IconProvider(persistence: store, writeQueue: writes) { _ in real }
        var displayed: [NSImage] = []
        await provider.loadIcon(for: app, customIconFile: nil, pixelSize: 64, retryDelays: [.zero]) {
            displayed.append($0)
        }
        XCTAssertEqual(displayed.count, 2)
        XCTAssertNotEqual(try png(XCTUnwrap(displayed.first)), try png(XCTUnwrap(displayed.last)))
        XCTAssertNil(provider.cachedIcon(for: app, customIconFile: nil, pixelSize: 64))
    }

    func testResourceReplacementChangesKeyEvenWithUnchangedDirectoryDate() throws {
        try writeInfo(icon: "Test")
        try FileManager.default.copyItem(at: fixture, to: artwork)
        let first = try scan()
        let before = try bundle.resourceValues(forKeys: [.contentModificationDateKey])
        let provider = IconProvider(persistence: store, writeQueue: writes)
        _ = provider.loadIconSync(for: first, customIconFile: nil)
        XCTAssertEqual(try scan().iconSource, first.iconSource)
        try Data(contentsOf: fixture).write(to: artwork, options: .atomic)
        let second = try scan()
        let after = try bundle.resourceValues(forKeys: [.contentModificationDateKey])
        XCTAssertEqual(before.contentModificationDate, after.contentModificationDate)
        XCTAssertEqual(first.id, second.id)
        XCTAssertNotEqual(first.iconSource, second.iconSource)
        XCTAssertNil(provider.cachedIcon(for: second, customIconFile: nil, pixelSize: 256))
        try Data("Assets".utf8).write(to: contents.appendingPathComponent("Resources/Assets.car"))
        XCTAssertNotEqual(try scan().iconSource, second.iconSource)
    }

    @MainActor
    func testTemporaryResultsNeverPersistAndRetriesAreBounded() async throws {
        try writeInfo()
        let app = try scan()
        let invalid = root.appendingPathComponent("Empty.app")
        try FileManager.default.createDirectory(at: invalid, withIntermediateDirectories: true)
        let workspace = NSWorkspace.shared
        let clear = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { _ in true }
        for image in [workspace.icon(for: .applicationBundle), workspace.icon(for: .application),
                      workspace.icon(forFile: invalid.path), clear] {
            var reads = 0
            let provider = IconProvider(persistence: store, writeQueue: writes) { _ in reads += 1; return image }
            await provider.loadIcon(for: app, customIconFile: nil, pixelSize: 64, retryDelays: [.zero, .zero]) { _ in }
            XCTAssertEqual(reads, 3)
            XCTAssertNil(provider.cachedIcon(for: app, customIconFile: nil, pixelSize: 64))
        }
        writes.sync {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: store.iconCacheDirectory.path).isEmpty)
    }

    @MainActor
    func testSystemBecomesReadyAndStopsRetrying() async throws {
        try writeInfo()
        let app = try scan()
        let generic = NSWorkspace.shared.icon(for: .applicationBundle)
        let real = try XCTUnwrap(NSImage(contentsOf: fixture))
        var reads = 0
        let provider = IconProvider(persistence: store, writeQueue: writes) { _ in
            reads += 1
            return reads == 1 ? generic : real
        }
        var displayed: [NSImage] = []
        await provider.loadIcon(for: app, customIconFile: nil, pixelSize: 64, retryDelays: [.zero, .zero]) {
            displayed.append($0)
        }
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(displayed.count, 2)
        XCTAssertTrue(provider.cachedIcon(for: app, customIconFile: nil, pixelSize: 64) === displayed.last)
    }

    @MainActor
    func testCancelledRequestStopsBeforeRetry() async throws {
        try writeInfo()
        let app = try scan()
        let generic = NSWorkspace.shared.icon(for: .applicationBundle)
        var reads = 0
        let provider = IconProvider(persistence: store, writeQueue: writes) { _ in reads += 1; return generic }
        let task = Task {
            await provider.loadIcon(for: app, customIconFile: nil, pixelSize: 64, retryDelays: [.zero]) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await task.value
        XCTAssertEqual(reads, 1)
    }

    func testCustomIconAndLayoutSurvivePartialInstallAndRescan() throws {
        let partial = try scan()
        let provider = IconProvider(persistence: store, writeQueue: writes) { _ in
            XCTFail("自定义图标应优先于系统图标")
            return NSImage()
        }
        let file = try provider.saveCustomIcon(from: fixture, for: partial.id)
        let folder = Folder(name: "工具", appIDs: [partial.id])
        let layout = Layout(pages: [[.folder(folder)]], customizations: [
            partial.id: AppCustomization(customName: "新名称", customIconFile: file)
        ])
        try store.saveLayout(layout)
        let saved = try Data(contentsOf: store.layoutFileURL)
        let custom = try Data(contentsOf: store.customIconURL(fileName: file))
        let original = provider.loadIconSync(for: partial, customIconFile: file)
        try writeInfo(icon: "Test")
        try FileManager.default.copyItem(at: fixture, to: artwork)
        let complete = try scan()
        let reloaded = provider.loadIconSync(for: complete, customIconFile: file)
        XCTAssertEqual(try png(original), try png(reloaded))
        let updated = LayoutEngine.reconcile(layout, installed: [complete], capacity: 20)
        XCTAssertEqual(updated.pages, layout.pages)
        XCTAssertEqual(updated.customizations, layout.customizations)
        XCTAssertEqual(try Data(contentsOf: store.layoutFileURL), saved)
        XCTAssertEqual(try Data(contentsOf: store.customIconURL(fileName: file)), custom)
    }
}
