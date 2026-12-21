import AppKit
import LaunchNovaCore

/// 应用级操作封装：启动、访达定位、显示简介、添加到程序坞、退出/强制退出
@MainActor
enum AppActions {

    /// 打开指定应用
    static func launch(_ app: AppRecord) {
        let url = URL(fileURLWithPath: app.path)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
    }

    /// 在访达中显示应用包
    static func showInFinder(_ app: AppRecord) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
    }

    /// 调用访达打开“显示简介”窗口
    static func showGetInfo(_ app: AppRecord) {
        let escaped = app.path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let scriptSource = """
        tell application "Finder"
            activate
            open information window of (POSIX file "\(escaped)" as alias)
        end tell
        """
        if let script = NSAppleScript(source: scriptSource) {
            var error: NSDictionary?
            script.executeAndReturnError(&error)
        }
    }

    /// 将应用添加到系统程序坞（需由调用方先行弹窗确认，因为会重启 Dock）
    static func addToDock(_ app: AppRecord) {
        let urlString = URL(fileURLWithPath: app.path).absoluteString
        let dictXML = "<dict><key>tile-data</key><dict><key>file-data</key><dict><key>_CFURLString</key><string>\(urlString)</string><key>_CFURLStringType</key><integer>15</integer></dict></dict></dict>"

        let defaultsProc = Process()
        defaultsProc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        defaultsProc.arguments = ["write", "com.apple.dock", "persistent-apps", "-array-add", dictXML]
        try? defaultsProc.run()
        defaultsProc.waitUntilExit()

        let killProc = Process()
        killProc.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        killProc.arguments = ["Dock"]
        try? killProc.run()
    }

    /// 查找指定路径对应的运行中应用实例
    static func runningApplications(for app: AppRecord) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { running in
            guard let url = running.bundleURL else { return false }
            return AppRecord.normalizePath(url.path) == app.path
        }
    }

    /// 正常退出应用
    static func terminate(_ app: AppRecord) {
        for running in runningApplications(for: app) {
            running.terminate()
        }
    }

    /// 强制退出应用
    static func forceTerminate(_ app: AppRecord) {
        for running in runningApplications(for: app) {
            running.forceTerminate()
        }
    }
}
