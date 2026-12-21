import XCTest
@testable import LaunchNovaCore

final class SearchIndexTests: XCTestCase {

    private func sampleApps() -> [AppRecord] {
        [
            AppRecord(bundleID: "com.tencent.xinWeChat", path: "/Applications/WeChat.app", name: "微信", englishName: "WeChat"),
            AppRecord(bundleID: "com.apple.Safari", path: "/System/Cryptexes/App/System/Applications/Safari.app", name: "Safari 浏览器", englishName: "Safari"),
            AppRecord(bundleID: "com.apple.dt.Xcode", path: "/Applications/Xcode.app", name: "Xcode", englishName: "Xcode"),
            AppRecord(bundleID: "com.microsoft.VSCode", path: "/Applications/Visual Studio Code.app", name: "Visual Studio Code", englishName: "Visual Studio Code"),
            AppRecord(bundleID: "com.netease.163music", path: "/Applications/NeteaseMusic.app", name: "网易云音乐", englishName: "NeteaseMusic"),
            AppRecord(bundleID: "com.apple.Notes", path: "/System/Applications/Notes.app", name: "备忘录", englishName: "Notes")
        ]
    }

    // 16. 拼音转换：中文与英文驼峰
    func testPinyinTransformerChineseAndCamelCase() {
        let wx = PinyinTransformer.transform("微信")
        XCTAssertEqual(wx.fullPinyin, "weixin")
        XCTAssertEqual(wx.initials, "wx")

        let qt = PinyinTransformer.transform("QuickTime Player")
        XCTAssertEqual(qt.initials, "qtp")
    }

    // 17. 首字母 wx 命中微信
    func testSearchInitialsHitsWeChat() {
        let index = SearchIndex(apps: sampleApps())
        let results = index.search(query: "wx")
        XCTAssertEqual(results.first?.app.name, "微信")
    }

    // 18. 全拼 weixin 命中微信
    func testSearchFullPinyinHitsWeChat() {
        let index = SearchIndex(apps: sampleApps())
        let results = index.search(query: "weixin")
        XCTAssertEqual(results.first?.app.name, "微信")
        XCTAssertEqual(results.first?.score, 100)
    }

    // 19. 英文前缀 saf 命中 Safari
    func testSearchPrefixHitsSafari() {
        let index = SearchIndex(apps: sampleApps())
        let results = index.search(query: "saf")
        XCTAssertEqual(results.first?.app.englishName, "Safari")
        XCTAssertGreaterThanOrEqual(results.first?.score ?? 0, 80)
    }

    // 20. 英文多词首字母 vsc 命中 VSCode
    func testSearchEnglishInitialsHitsVSCode() {
        let index = SearchIndex(apps: sampleApps())
        let results = index.search(query: "vsc")
        XCTAssertEqual(results.first?.app.name, "Visual Studio Code")
    }

    // 21. 模糊子序列匹配 xde -> Xcode
    func testSearchFuzzySubsequence() {
        let index = SearchIndex(apps: sampleApps())
        let results = index.search(query: "xde")
        XCTAssertTrue(results.contains { $0.app.name == "Xcode" })
    }

    // 22. 隐藏应用默认不出现，开启后可见
    func testSearchHiddenAppFiltering() {
        let apps = sampleApps()
        let wechatID = apps[0].id
        let customs = [wechatID: AppCustomization(isHidden: true)]
        let index = SearchIndex(apps: apps, customizations: customs)

        let hiddenExcluded = index.search(query: "wx", includeHidden: false, customizations: customs)
        XCTAssertFalse(hiddenExcluded.contains { $0.app.id == wechatID })

        let hiddenIncluded = index.search(query: "wx", includeHidden: true, customizations: customs)
        XCTAssertTrue(hiddenIncluded.contains { $0.app.id == wechatID })
    }

    // 23. 同分时按使用频次排序
    func testSearchTieBreaksByUsageCount() {
        let apps = [
            AppRecord(path: "/Applications/AlphaOne.app", name: "AlphaOne"),
            AppRecord(path: "/Applications/AlphaTwo.app", name: "AlphaTwo")
        ]
        let usage = [
            apps[1].id: AppUsageRecord(appID: apps[1].id, launchCount: 42),
            apps[0].id: AppUsageRecord(appID: apps[0].id, launchCount: 2)
        ]
        let index = SearchIndex(apps: apps)
        let results = index.search(query: "alpha", usage: usage)
        XCTAssertEqual(results.map(\.app.name), ["AlphaTwo", "AlphaOne"])
    }

    // 24. 自定义名称检索与 Bundle ID 检索
    func testSearchCustomNameAndBundleID() {
        let apps = sampleApps()
        let notesID = apps[5].id
        let customs = [notesID: AppCustomization(customName: "我的小本本")]
        let index = SearchIndex(apps: apps, customizations: customs)

        let byCustom = index.search(query: "wdxbb", customizations: customs)
        XCTAssertEqual(byCustom.first?.app.id, notesID)

        let byBundle = index.search(query: "163music")
        XCTAssertEqual(byBundle.first?.app.name, "网易云音乐")
    }
}
