import Foundation

/// 统一从 Bundle.main 读取本地化文案（不使用 SwiftPM Bundle.module）
@inline(__always)
func L(_ key: String) -> String {
    NSLocalizedString(key, tableName: nil, bundle: .main, value: key, comment: "")
}

/// 带格式化参数的本地化文案
func L(_ key: String, _ args: CVarArg...) -> String {
    String(format: L(key), arguments: args)
}
