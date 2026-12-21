import AppKit
import LaunchNovaCore

/// 应用卸载执行器：一律安全移至废纸篓，无写权限项目汇总后通过管理员授权移动
@MainActor
enum UninstallerService {

    struct UninstallResult {
        let trashedCount: Int
        let failedPaths: [String]
    }

    static func uninstall(items: [LeftoverItem]) -> UninstallResult {
        let fm = FileManager.default
        var trashedCount = 0
        var adminPaths: [String] = []
        var failedPaths: [String] = []

        for item in items {
            if item.requiresAdmin {
                adminPaths.append(item.path)
                continue
            }
            let url = URL(fileURLWithPath: item.path)
            do {
                try fm.trashItem(at: url, resultingItemURL: nil)
                trashedCount += 1
            } catch {
                // 权限不足时降级为管理员统一移动
                adminPaths.append(item.path)
            }
        }

        if !adminPaths.isEmpty {
            let ok = moveToTrashWithAdmin(paths: adminPaths)
            if ok {
                trashedCount += adminPaths.count
            } else {
                failedPaths.append(contentsOf: adminPaths)
            }
        }

        return UninstallResult(trashedCount: trashedCount, failedPaths: failedPaths)
    }

    /// 使用 NSAppleScript + quoted form of 安全转义所有路径，以管理员权限移入用户废纸篓
    private static func moveToTrashWithAdmin(paths: [String]) -> Bool {
        let trashPath = (NSHomeDirectory() as NSString).appendingPathComponent(".Trash")
        let escapedTrash = appleScriptQuoted(trashPath)

        let commands = paths.map { path -> String in
            let escapedSrc = appleScriptQuoted(path)
            let baseName = URL(fileURLWithPath: path).lastPathComponent
            let stamp = Int(Date().timeIntervalSince1970)
            let dest = (trashPath as NSString).appendingPathComponent("\(baseName)-\(stamp)")
            let escapedDest = appleScriptQuoted(dest)
            return "mv -f \(escapedSrc) \(escapedDest) 2>/dev/null || mv -f \(escapedSrc) \(escapedTrash)/"
        }.joined(separator: " && ")

        let source = """
        do shell script "\(commands.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))" with administrator privileges
        """

        guard let script = NSAppleScript(source: source) else { return false }
        var error: NSDictionary?
        _ = script.executeAndReturnError(&error)
        return error == nil
    }

    /// 单引号安全转义（等效于 AppleScript 的 quoted form of）
    private static func appleScriptQuoted(_ path: String) -> String {
        let escaped = path.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }
}
