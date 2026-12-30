import Foundation

/// 在扫描线程采集，不在滑动、悬停或单元格重绘时访问磁盘。
public struct AppIconSource: Codable, Hashable, Sendable {
    public let revision: String
    public let iconFile: String?
    public let isReady: Bool

    init(bundle: URL, info: [String: Any], fm: FileManager) {
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)

        func stamp(_ url: URL) -> String? {
            guard let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let date = attrs[.modificationDate] as? Date else { return nil }
            let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
            let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
            return "\(inode):\(size):\(date.timeIntervalSince1970.bitPattern)"
        }

        func filename(_ key: String) -> String? {
            guard let value = info[key] as? String, PersistenceStore.isValidIconName(value) else { return nil }
            return value
        }

        let name = filename("CFBundleIconFile") ?? filename("CFBundleIconName")
        let file = name.map { $0.lowercased().hasSuffix(".icns") ? $0 : $0 + ".icns" }
        let artwork = file.flatMap { stamp(resources.appendingPathComponent($0)) }
        let assets = stamp(resources.appendingPathComponent("Assets.car"))
        let executable = filename("CFBundleExecutable")
        let binary = executable.flatMap { stamp(contents.appendingPathComponent("MacOS/\($0)")) }

        iconFile = file
        // 访达替身本身没有 Contents，图标仍由系统按替身路径解析。
        let alias = info.isEmpty && (try? bundle.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) == true
        isReady = alias || (!info.isEmpty && (executable == nil || binary != nil)
            && (file == nil || artwork != nil || assets != nil))
        // 复制 Contents 内的文件不一定会更新 .app 自身的修改时间。
        let parts: [String?] = [
            stamp(bundle), stamp(contents.appendingPathComponent("Info.plist")),
            info["CFBundleVersion"] as? String, info["CFBundleShortVersionString"] as? String,
            binary, file, artwork, assets
        ]
        revision = parts.map { $0 ?? "-" }.joined(separator: "|")
    }
}
