import AppKit
import ApplicationServices
import Carbon

/// 系统权限类型
enum PermissionKind: String, CaseIterable, Identifiable, Sendable {
    case accessibility
    case fullDiskAccess
    case automation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accessibility: return "辅助功能"
        case .fullDiskAccess: return "完全磁盘访问"
        case .automation: return "访达自动化"
        }
    }

    var systemImage: String {
        switch self {
        case .accessibility: return "accessibility"
        case .fullDiskAccess: return "internaldrive.fill"
        case .automation: return "macwindow.on.rectangle"
        }
    }

    var tintColorHex: String {
        switch self {
        case .accessibility: return "#3B82F6"
        case .fullDiskAccess: return "#6366F1"
        case .automation: return "#14B8A6"
        }
    }

    var summary: String {
        switch self {
        case .accessibility:
            return "用于多指触控板捏合/张开手势与 F4 启动台按键拦截。"
        case .fullDiskAccess:
            return "仅用于在卸载第三方应用时深度扫描 ~/Library/Containers 沙盒残留。"
        case .automation:
            return "用于右键“显示简介”以及卸载受保护项目时的系统管理员确认。"
        }
    }

    var supportsDragDropToSettings: Bool {
        self == .accessibility || self == .fullDiskAccess
    }
}

/// 权限实时状态
enum PermissionStatus: Equatable, Sendable {
    case granted
    case notDetermined
    case denied

    var isGranted: Bool { self == .granted }

    var badgeText: String {
        switch self {
        case .granted: return "已授权"
        case .notDetermined: return "未授权"
        case .denied: return "已拒绝"
        }
    }
}

/// 系统权限状态检测、交互式请求与系统设置直达中心
/// 说明：获取已安装应用列表与统计使用频次均不需要任何额外磁盘权限
@MainActor
enum PermissionCenter {

    /// 检测辅助功能权限状态
    static func isAccessibilityGranted(prompt: Bool = false) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// 检测完全磁盘访问权限状态（探测受 TCC 保护的用户目录）
    static func isFullDiskAccessGranted() -> Bool {
        let home = NSHomeDirectory()
        let probes = [
            "\(home)/Library/Safari/Bookmarks.plist",
            "\(home)/Library/Safari",
            "\(home)/Library/Mail",
            "\(home)/Library/Application Support/com.apple.TCC/TCC.db"
        ]
        let fm = FileManager.default
        for path in probes {
            if fm.isReadableFile(atPath: path) {
                return true
            }
            if (try? fm.contentsOfDirectory(atPath: path)) != nil {
                return true
            }
        }
        return false
    }

    /// 无弹窗查询访达自动化权限状态
    static func automationStatus() -> PermissionStatus {
        let status = queryFinderAutomation(askUserIfNeeded: false)
        switch status {
        case noErr:
            return .granted
        case OSStatus(errAEEventNotPermitted):
            return .denied
        default:
            return .notDetermined
        }
    }

    /// 统一查询指定权限的当前状态
    static func status(for kind: PermissionKind) -> PermissionStatus {
        switch kind {
        case .accessibility:
            return isAccessibilityGranted(prompt: false) ? .granted : .notDetermined
        case .fullDiskAccess:
            return isFullDiskAccessGranted() ? .granted : .notDetermined
        case .automation:
            return automationStatus()
        }
    }

    /// 交互式触发授权（辅助功能触发系统弹窗并跳设置；完全磁盘访问跳设置；访达自动化直接弹出原生确认框）
    static func request(_ kind: PermissionKind, completion: (@MainActor (PermissionStatus) -> Void)? = nil) {
        switch kind {
        case .accessibility:
            openAccessibilitySettings()
            completion?(status(for: .accessibility))

        case .fullDiskAccess:
            openFullDiskAccessSettings()
            completion?(status(for: .fullDiskAccess))

        case .automation:
            let current = automationStatus()
            if current == .denied {
                openAutomationSettings()
                completion?(.denied)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let rc = queryFinderAutomation(askUserIfNeeded: true)
                let next: PermissionStatus
                if rc == noErr {
                    next = .granted
                } else if rc == OSStatus(errAEEventNotPermitted) {
                    next = .denied
                } else {
                    next = .notDetermined
                }
                Task { @MainActor in
                    if next == .denied {
                        openAutomationSettings()
                    }
                    completion?(next)
                }
            }
        }
    }

    static func openAccessibilitySettings() {
        _ = isAccessibilityGranted(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    /// 在访达中选中当前运行中的 LaunchNova.app（方便用户通过系统设置的 “+” 按钮快速添加）
    static func revealCurrentAppInFinder() {
        let appURL = currentAppBundleURL()
        NSWorkspace.shared.activateFileViewerSelecting([appURL])
    }

    /// 获取当前应用包 URL（用于拖放授权与访达定位）
    static func currentAppBundleURL() -> URL {
        let mainURL = Bundle.main.bundleURL
        if mainURL.pathExtension.lowercased() == "app" {
            return mainURL
        }
        let installed = URL(fileURLWithPath: "/Applications/LaunchNova.app")
        if FileManager.default.fileExists(atPath: installed.path) {
            return installed
        }
        return mainURL
    }

    private nonisolated static func queryFinderAutomation(askUserIfNeeded: Bool) -> OSStatus {
        let bundleID = "com.apple.finder"
        var targetDesc = AEAddressDesc()
        let createErr = bundleID.withCString { cStr in
            AECreateDesc(
                DescType(typeApplicationBundleID),
                cStr,
                strlen(cStr),
                &targetDesc
            )
        }
        guard createErr == noErr else { return OSStatus(createErr) }
        defer { AEDisposeDesc(&targetDesc) }

        return AEDeterminePermissionToAutomateTarget(
            &targetDesc,
            AEEventClass(typeWildCard),
            AEEventID(typeWildCard),
            askUserIfNeeded
        )
    }
}
