import Foundation

/// 中文拼音与英文词首字母提取工具（基于 CoreFoundation CFStringTransform，零依赖）
public enum PinyinTransformer {

    public struct PinyinResult: Equatable, Sendable {
        /// 带空格分词的小写无音标拉丁文本，如 "wei xin" 或 "visual studio code"
        public let spacedLatin: String
        /// 连续无空格全拼，如 "weixin"
        public let fullPinyin: String
        /// 首字母拼接，如 "wx" 或 "vsc"
        public let initials: String
        /// 词/音节数组，如 ["wei", "xin"]
        public let tokens: [String]
    }

    /// 将任意中英文字符串转换为拼音全拼与首字母
    public static func transform(_ input: String) -> PinyinResult {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return PinyinResult(spacedLatin: "", fullPinyin: "", initials: "", tokens: [])
        }

        // 先对英文驼峰做分词预拆分（例如 "WeChat" -> "We Chat"，便于提取首字母 "wc"）
        let splitCamel = splitCamelCase(trimmed)

        let mutable = NSMutableString(string: splitCamel) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let latin = (mutable as String).lowercased()

        // 仅保留字母数字分词
        let tokens = latin
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }

        let spaced = tokens.joined(separator: " ")
        let full = tokens.joined()
        let initials = String(tokens.compactMap(\.first))

        return PinyinResult(
            spacedLatin: spaced,
            fullPinyin: full,
            initials: initials,
            tokens: tokens
        )
    }

    /// 将英文驼峰词拆分（如 "QuickTime" -> "Quick Time"，"VSCode" -> "VS Code"）
    private static func splitCamelCase(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        guard scalars.count > 1 else { return text }

        var output = String()
        output.reserveCapacity(text.count + 4)

        for i in scalars.indices {
            let cur = scalars[i]
            if i > 0 {
                let prev = scalars[i - 1]
                let isPrevLowerOrDigit = CharacterSet.lowercaseLetters.contains(prev) || CharacterSet.decimalDigits.contains(prev)
                let isCurUpper = CharacterSet.uppercaseLetters.contains(cur)
                if isPrevLowerOrDigit && isCurUpper {
                    output.append(" ")
                } else if i + 1 < scalars.count {
                    let next = scalars[i + 1]
                    if CharacterSet.uppercaseLetters.contains(prev)
                        && CharacterSet.uppercaseLetters.contains(cur)
                        && CharacterSet.lowercaseLetters.contains(next) {
                        output.append(" ")
                    }
                }
            }
            output.unicodeScalars.append(cur)
        }
        return output
    }
}
