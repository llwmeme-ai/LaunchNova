import Foundation

/// 单条搜索命中结果
public struct SearchResult: Equatable, Identifiable, Sendable {
    public let app: AppRecord
    public let score: Int
    public var id: String { app.id }

    public init(app: AppRecord, score: Int) {
        self.app = app
        self.score = score
    }
}

/// 预构建的搜索索引：支持名称、自定义名、英文名、Bundle ID、拼音全拼、拼音首字母与模糊子序列匹配
public struct SearchIndex: Sendable {
    private struct Entry: Sendable {
        let app: AppRecord
        let displayNameLower: String
        let rawNameLower: String
        let englishNameLower: String
        let bundleIDLower: String
        let displayPinyin: PinyinTransformer.PinyinResult
        let rawPinyin: PinyinTransformer.PinyinResult
        let englishPinyin: PinyinTransformer.PinyinResult
        let allWords: [String]
    }

    private let entries: [Entry]

    public init(apps: [AppRecord], customizations: [String: AppCustomization] = [:]) {
        self.entries = apps.map { app in
            let customName = customizations[app.id]?.customName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (customName?.isEmpty == false) ? customName! : app.name
            let displayLower = displayName.lowercased()
            let rawLower = app.name.lowercased()
            let englishLower = (app.englishName ?? "").lowercased()
            let bundleLower = (app.bundleID ?? "").lowercased()

            let displayPy = PinyinTransformer.transform(displayName)
            let rawPy = (rawLower == displayLower) ? displayPy : PinyinTransformer.transform(app.name)
            let engPy = englishLower.isEmpty
                ? PinyinTransformer.PinyinResult(spacedLatin: "", fullPinyin: "", initials: "", tokens: [])
                : PinyinTransformer.transform(app.englishName ?? "")

            var words: [String] = []
            words.append(contentsOf: displayPy.tokens)
            if rawLower != displayLower {
                words.append(contentsOf: rawPy.tokens)
            }
            words.append(contentsOf: engPy.tokens)
            words.append(contentsOf: bundleLower.split(separator: ".").map(String.init))

            return Entry(
                app: app,
                displayNameLower: displayLower,
                rawNameLower: rawLower,
                englishNameLower: englishLower,
                bundleIDLower: bundleLower,
                displayPinyin: displayPy,
                rawPinyin: rawPy,
                englishPinyin: engPy,
                allWords: words
            )
        }
    }

    /// 执行搜索，返回按得分降序 -> 使用频次降序 -> 名称升序排列的结果
    public func search(
        query: String,
        usage: [String: AppUsageRecord] = [:],
        includeHidden: Bool = false,
        customizations: [String: AppCustomization] = [:]
    ) -> [SearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let qLower = trimmed.lowercased()
        let qCompact = qLower.components(separatedBy: .whitespacesAndNewlines).joined()

        var hits: [SearchResult] = []
        hits.reserveCapacity(16)

        for entry in entries {
            if !includeHidden && customizations[entry.app.id]?.isHidden == true {
                continue
            }
            let score = scoreEntry(entry, queryLower: qLower, queryCompact: qCompact)
            if score > 0 {
                hits.append(SearchResult(app: entry.app, score: score))
            }
        }

        hits.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            let lCount = usage[lhs.app.id]?.launchCount ?? 0
            let rCount = usage[rhs.app.id]?.launchCount ?? 0
            if lCount != rCount {
                return lCount > rCount
            }
            return lhs.app.name.localizedStandardCompare(rhs.app.name) == .orderedAscending
        }

        return hits
    }

    /// 打分规则：
    /// 完全相等 100 > 前缀 80 > 单词前缀 70 > 首字母前缀 65 > 包含 50 > 模糊子序列 30（按间隙扣分）
    private func scoreEntry(_ entry: Entry, queryLower: String, queryCompact: String) -> Int {
        var best = 0

        let primaryFields = [
            entry.displayNameLower,
            entry.rawNameLower,
            entry.englishNameLower,
            entry.displayPinyin.fullPinyin,
            entry.rawPinyin.fullPinyin
        ].filter { !$0.isEmpty }

        // 1. 完全相等（100）
        for field in primaryFields {
            if field == queryLower || field == queryCompact {
                return 100
            }
        }
        if !entry.bundleIDLower.isEmpty && entry.bundleIDLower == queryLower {
            return 100
        }

        // 2. 前缀匹配（80）
        for field in primaryFields {
            if field.hasPrefix(queryLower) || (!queryCompact.isEmpty && field.hasPrefix(queryCompact)) {
                best = max(best, 80)
            }
        }

        // 3. 单词前缀匹配（70）
        if best < 70 {
            for word in entry.allWords where word.hasPrefix(queryLower) || word.hasPrefix(queryCompact) {
                best = max(best, 70)
                break
            }
        }

        // 4. 拼音首字母 / 英文词首字母前缀（65）
        if best < 65 && !queryCompact.isEmpty {
            let initialsList = [
                entry.displayPinyin.initials,
                entry.rawPinyin.initials,
                entry.englishPinyin.initials
            ].filter { !$0.isEmpty }

            for initials in initialsList {
                if initials == queryCompact {
                    best = max(best, 68)
                } else if initials.hasPrefix(queryCompact) {
                    best = max(best, 65)
                }
            }
        }

        // 5. 包含匹配（50）
        if best < 50 {
            for field in primaryFields {
                if field.contains(queryLower) || (!queryCompact.isEmpty && field.contains(queryCompact)) {
                    best = max(best, 50)
                    break
                }
            }
            if best < 50 && !entry.bundleIDLower.isEmpty && entry.bundleIDLower.contains(queryLower) {
                best = max(best, 48)
            }
            if best < 50 && !queryCompact.isEmpty {
                for initials in [entry.displayPinyin.initials, entry.rawPinyin.initials, entry.englishPinyin.initials] {
                    if !initials.isEmpty && initials.contains(queryCompact) {
                        best = max(best, 46)
                        break
                    }
                }
            }
        }

        // 6. 模糊子序列匹配（30 起步，按字符间隙与起始偏移扣分）
        if best < 30 && !queryCompact.isEmpty {
            let candidates = primaryFields + [entry.displayPinyin.initials, entry.englishPinyin.initials]
            for candidate in candidates where !candidate.isEmpty {
                if let fuzzy = fuzzySubsequenceScore(query: queryCompact, target: candidate) {
                    best = max(best, fuzzy)
                }
            }
        }

        return best
    }

    /// 模糊子序列匹配，最高 30 分，最低 10 分
    private func fuzzySubsequenceScore(query: String, target: String) -> Int? {
        let qChars = Array(query)
        let tChars = Array(target)
        guard !qChars.isEmpty, qChars.count <= tChars.count else { return nil }

        var qi = 0
        var firstMatchIdx = -1
        var lastMatchIdx = -1
        var totalGap = 0

        for (ti, ch) in tChars.enumerated() {
            if ch == qChars[qi] {
                if firstMatchIdx == -1 {
                    firstMatchIdx = ti
                } else {
                    totalGap += (ti - lastMatchIdx - 1)
                }
                lastMatchIdx = ti
                qi += 1
                if qi == qChars.count {
                    break
                }
            }
        }

        guard qi == qChars.count else { return nil }
        let penalty = min(20, totalGap * 2 + min(firstMatchIdx, 6))
        return max(10, 30 - penalty)
    }
}
