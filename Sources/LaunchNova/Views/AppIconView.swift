import SwiftUI
import LaunchNovaCore

/// 主网格、文件夹和常用栏共享加载流程。资源更新只重启图标任务，保留单元格交互状态。
struct AppIconView<Content: View>: View {
    let app: AppRecord
    let customIconFile: String?
    let pixelSize: Int
    let isSnapshotMode: Bool
    let provider: IconProvider
    @ViewBuilder let content: (NSImage?) -> Content

    @State private var loaded: (id: String, image: NSImage)?

    var body: some View {
        if isSnapshotMode {
            content(provider.loadIconSync(for: app, customIconFile: customIconFile, pixelSize: pixelSize))
        } else {
            let id = provider.requestID(for: app, customIconFile: customIconFile, pixelSize: pixelSize)
            let image = loaded?.id == id ? loaded?.image :
                provider.cachedIcon(for: app, customIconFile: customIconFile, pixelSize: pixelSize)
            content(image)
                .task(id: id) {
                    await provider.loadIcon(for: app, customIconFile: customIconFile, pixelSize: pixelSize) {
                        loaded = (id, $0)
                    }
                }
        }
    }
}
