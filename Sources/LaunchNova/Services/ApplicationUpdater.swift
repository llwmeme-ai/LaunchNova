import AppKit
import Combine
import Sparkle

/// 菜单和设置共用同一个更新会话。快照渲染和未打包的命令行程序不启动更新。
@MainActor
final class ApplicationUpdater: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = ApplicationUpdater()

    private var controller: SPUStandardUpdaterController?
    @Published private(set) var canCheck = false
    @Published private(set) var checksAutomatically = false
    @Published private(set) var installsAutomatically = false
    @Published private(set) var lastCheck: Date?

    func start() {
        guard controller == nil, Bundle.main.bundleIdentifier == "com.llw.LaunchNova",
              Bundle.main.bundleURL.pathExtension == "app" else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil
        )
        self.controller = controller
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$checksAutomatically)
        updater.publisher(for: \.automaticallyDownloadsUpdates).assign(to: &$installsAutomatically)
        updater.publisher(for: \.lastUpdateCheckDate).assign(to: &$lastCheck)
        controller.startUpdater()
    }

    func check() {
        guard let controller, controller.updater.canCheckForUpdates else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    func setAutomaticChecks(_ enabled: Bool) {
        guard let updater = controller?.updater else { return }
        if !enabled { updater.automaticallyDownloadsUpdates = false }
        updater.automaticallyChecksForUpdates = enabled
    }

    func setAutomaticInstallation(_ enabled: Bool) {
        guard let updater = controller?.updater, updater.automaticallyChecksForUpdates else { return }
        updater.automaticallyDownloadsUpdates = enabled
    }

    /// 通用包和单架构包都按当前运行的架构选择更新源。
    func feedURLString(for updater: SPUUpdater) -> String? {
        #if arch(x86_64)
        return updater.hostBundle.object(forInfoDictionaryKey: "LaunchNovaIntelFeedURL") as? String
        #else
        return nil
        #endif
    }
}
