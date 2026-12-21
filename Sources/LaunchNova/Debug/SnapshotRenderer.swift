import AppKit
import SwiftUI
import LaunchNovaCore

/// 离屏渲染调试工具：支持命令行 `--render-snapshot <png> [--page N] [--search q] [--width 1512 --height 982]`
/// 使用真实已安装应用渲染主启动台画面并写出 Retina PNG，便于阶段评审与视觉验收
@MainActor
enum SnapshotRenderer {

    struct Options {
        let outputPath: String
        let page: Int
        let searchQuery: String
        let width: CGFloat
        let height: CGFloat
    }

    /// 解析命令行参数；如果未传 `--render-snapshot` 返回 nil
    static func parseArguments(_ args: [String] = CommandLine.arguments) -> Options? {
        guard let idx = args.firstIndex(of: "--render-snapshot"), idx + 1 < args.count else {
            return nil
        }
        let outputPath = args[idx + 1]
        var page = 0
        var searchQuery = ""
        var width: CGFloat = 1512
        var height: CGFloat = 982

        var i = 1
        while i < args.count {
            switch args[i] {
            case "--page" where i + 1 < args.count:
                page = max(0, Int(args[i + 1]) ?? 0)
                i += 2
            case "--search" where i + 1 < args.count:
                searchQuery = args[i + 1]
                i += 2
            case "--width" where i + 1 < args.count:
                if let w = Double(args[i + 1]), w > 300 { width = CGFloat(w) }
                i += 2
            case "--height" where i + 1 < args.count:
                if let h = Double(args[i + 1]), h > 200 { height = CGFloat(h) }
                i += 2
            default:
                i += 1
            }
        }

        return Options(outputPath: outputPath, page: page, searchQuery: searchQuery, width: width, height: height)
    }

    /// 执行离屏渲染并写出 PNG 文件
    static func render(options: Options) throws {
        let prefs = PreferencesStore()
        let library = AppLibrary(preferences: prefs)
        library.loadSynchronouslyForSnapshot()

        let vm = LauncherViewModel(library: library, preferences: prefs)
        vm.isSnapshotMode = true
        vm.isPresented = true
        vm.presentationProgress = 1.0
        vm.prepareForPresentation(on: NSScreen.main)
        vm.goToPage(options.page)
        if !options.searchQuery.isEmpty {
            vm.searchQuery = options.searchQuery
        }

        let interaction = InteractionController(viewModel: vm)
        let rootView = LauncherRootView(viewModel: vm, interaction: interaction)
            .frame(width: options.width, height: options.height)

        let renderer = ImageRenderer(content: rootView)
        renderer.proposedSize = ProposedViewSize(width: options.width, height: options.height)
        renderer.scale = 2.0

        guard let cgImage = renderer.cgImage else {
            throw NSError(domain: "LaunchNova.SnapshotRenderer", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "ImageRenderer 未能生成离屏 CGImage"
            ])
        }

        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "LaunchNova.SnapshotRenderer", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "无法编码快照为 PNG 数据"
            ])
        }

        let outURL = URL(fileURLWithPath: options.outputPath)
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try pngData.write(to: outURL, options: .atomic)
        print("已渲染快照：\(outURL.path)（应用总数：\(library.allApps.count)，页数：\(vm.pageCount)）")
    }
}
