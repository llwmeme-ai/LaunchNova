import Foundation
import Observation
import LaunchNovaCore
import Carbon

/// 全局偏好设置状态源，与 UserDefaults 实时同步
@MainActor
@Observable
final class PreferencesStore {
    private let defaults: UserDefaults

    var displayMode: DisplayMode {
        didSet { defaults.set(displayMode.rawValue, forKey: PrefKey.displayMode.rawValue) }
    }
    var rows: Int {
        didSet {
            let clamped = min(max(rows, 3), 10)
            if clamped != rows { rows = clamped }
            defaults.set(rows, forKey: PrefKey.rows.rawValue)
        }
    }
    var columns: Int {
        didSet {
            let clamped = min(max(columns, 3), 10)
            if clamped != columns { columns = clamped }
            defaults.set(columns, forKey: PrefKey.columns.rawValue)
        }
    }
    var iconSize: Double {
        didSet {
            let clamped = min(max(iconSize, 48), 160)
            if clamped != iconSize { iconSize = clamped }
            defaults.set(iconSize, forKey: PrefKey.iconSize.rawValue)
        }
    }
    var labelFontSize: Double {
        didSet {
            let clamped = min(max(labelFontSize, 10), 18)
            if clamped != labelFontSize { labelFontSize = clamped }
            defaults.set(labelFontSize, forKey: PrefKey.labelFontSize.rawValue)
        }
    }
    var showLabels: Bool {
        didSet { defaults.set(showLabels, forKey: PrefKey.showLabels.rawValue) }
    }
    var backgroundStyle: BackgroundStyle {
        didSet { defaults.set(backgroundStyle.rawValue, forKey: PrefKey.backgroundStyle.rawValue) }
    }
    var blurRadius: Double {
        didSet {
            let clamped = min(max(blurRadius, 0), 100)
            if clamped != blurRadius { blurRadius = clamped }
            defaults.set(blurRadius, forKey: PrefKey.blurRadius.rawValue)
        }
    }
    var dimAmount: Double {
        didSet {
            let clamped = min(max(dimAmount, 0), 0.85)
            if clamped != dimAmount { dimAmount = clamped }
            defaults.set(dimAmount, forKey: PrefKey.dimAmount.rawValue)
        }
    }
    var customBackgroundPath: String {
        didSet { defaults.set(customBackgroundPath, forKey: PrefKey.customBackgroundPath.rawValue) }
    }
    var showFrequentRow: Bool {
        didSet { defaults.set(showFrequentRow, forKey: PrefKey.showFrequentRow.rawValue) }
    }
    var folderHoverStyle: FolderHoverStyle {
        didSet { defaults.set(folderHoverStyle.rawValue, forKey: PrefKey.folderHoverStyle.rawValue) }
    }
    var animationSpeed: Double {
        didSet {
            let clamped = min(max(animationSpeed, 0.5), 2.0)
            if clamped != animationSpeed { animationSpeed = clamped }
            defaults.set(animationSpeed, forKey: PrefKey.animationSpeed.rawValue)
        }
    }
    var sortMode: SortMode {
        didSet { defaults.set(sortMode.rawValue, forKey: PrefKey.sortMode.rawValue) }
    }
    var sortDirection: SortDirection {
        didSet { defaults.set(sortDirection.rawValue, forKey: PrefKey.sortDirection.rawValue) }
    }
    var folderPlacement: FolderPlacement {
        didSet { defaults.set(folderPlacement.rawValue, forKey: PrefKey.folderPlacement.rawValue) }
    }
    var sortInsideFolders: Bool {
        didSet { defaults.set(sortInsideFolders, forKey: PrefKey.sortInsideFolders.rawValue) }
    }
    var autoCategorizeNewApps: Bool {
        didSet { defaults.set(autoCategorizeNewApps, forKey: PrefKey.autoCategorizeNewApps.rawValue) }
    }
    var showNewAppBadges: Bool {
        didSet { defaults.set(showNewAppBadges, forKey: PrefKey.showNewAppBadges.rawValue) }
    }
    var targetScreen: TargetScreen {
        didSet { defaults.set(targetScreen.rawValue, forKey: PrefKey.targetScreen.rawValue) }
    }
    var idleReturnDelay: IdleReturnDelay {
        didSet { defaults.set(idleReturnDelay.rawValue, forKey: PrefKey.idleReturnDelay.rawValue) }
    }
    var clickEmptyToClose: Bool {
        didSet { defaults.set(clickEmptyToClose, forKey: PrefKey.clickEmptyToClose.rawValue) }
    }
    /// 唤醒启动台时是否隐藏系统程序坞（默认不隐藏）
    var hideDockWhenActive: Bool {
        didSet { defaults.set(hideDockWhenActive, forKey: PrefKey.hideDockWhenActive.rawValue) }
    }
    /// 是否自动预留顶部安全区以避让刘海与第三方灵动岛（默认开启）
    var avoidNotchArea: Bool {
        didSet { defaults.set(avoidNotchArea, forKey: PrefKey.avoidNotchArea.rawValue) }
    }
    var showMenuBarIcon: Bool {
        didSet { defaults.set(showMenuBarIcon, forKey: PrefKey.showMenuBarIcon.rawValue) }
    }
    var showDockIcon: Bool {
        didSet { defaults.set(showDockIcon, forKey: PrefKey.showDockIcon.rawValue) }
    }
    var showHiddenInSearch: Bool {
        didSet { defaults.set(showHiddenInSearch, forKey: PrefKey.showHiddenInSearch.rawValue) }
    }
    /// 默认快捷键：⌥Space（keyCode = 49, optionKey）
    var hotKeyCode: UInt32 {
        didSet { defaults.set(Int(hotKeyCode), forKey: PrefKey.hotKeyCode.rawValue) }
    }
    var hotKeyModifiers: UInt32 {
        didSet { defaults.set(Int(hotKeyModifiers), forKey: PrefKey.hotKeyModifiers.rawValue) }
    }
    var enableF4Key: Bool {
        didSet { defaults.set(enableF4Key, forKey: PrefKey.enableF4Key.rawValue) }
    }
    var hotCorner: HotCorner {
        didSet { defaults.set(hotCorner.rawValue, forKey: PrefKey.hotCorner.rawValue) }
    }
    var hotCornerModifiers: UInt {
        didSet { defaults.set(Int(hotCornerModifiers), forKey: PrefKey.hotCornerModifiers.rawValue) }
    }
    var enablePinchGesture: Bool {
        didSet {
            defaults.set(enablePinchGesture, forKey: PrefKey.enablePinchGesture.rawValue)
            if enablePinchGesture && trackpadPinchMode == .off {
                trackpadPinchMode = .fourOrFiveFingers
            } else if !enablePinchGesture && trackpadPinchMode != .off {
                trackpadPinchMode = .off
            }
        }
    }
    var trackpadPinchMode: TrackpadPinchMode {
        didSet {
            defaults.set(trackpadPinchMode.rawValue, forKey: PrefKey.trackpadPinchMode.rawValue)
            let shouldEnable = (trackpadPinchMode != .off)
            if enablePinchGesture != shouldEnable {
                enablePinchGesture = shouldEnable
            }
        }
    }
    var customScanPaths: [String] {
        didSet { defaults.set(customScanPaths, forKey: PrefKey.customScanPaths.rawValue) }
    }
    var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: PrefKey.hasCompletedOnboarding.rawValue) }
    }

    var pageCapacity: Int {
        max(1, rows * columns)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let modeRaw = defaults.string(forKey: PrefKey.displayMode.rawValue)
        self.displayMode = modeRaw.flatMap(DisplayMode.init(rawValue:)) ?? .fullScreenPaged

        let savedRows = defaults.integer(forKey: PrefKey.rows.rawValue)
        self.rows = savedRows > 0 ? min(max(savedRows, 3), 10) : 5

        let savedCols = defaults.integer(forKey: PrefKey.columns.rawValue)
        self.columns = savedCols > 0 ? min(max(savedCols, 3), 10) : 7

        let savedIcon = defaults.double(forKey: PrefKey.iconSize.rawValue)
        self.iconSize = savedIcon > 0 ? min(max(savedIcon, 48), 160) : 96

        let savedLabel = defaults.double(forKey: PrefKey.labelFontSize.rawValue)
        self.labelFontSize = savedLabel > 0 ? min(max(savedLabel, 10), 18) : 14

        self.showLabels = defaults.object(forKey: PrefKey.showLabels.rawValue) as? Bool ?? true

        let bgRaw = defaults.string(forKey: PrefKey.backgroundStyle.rawValue)
        self.backgroundStyle = bgRaw.flatMap(BackgroundStyle.init(rawValue:)) ?? .blurredWallpaper

        self.blurRadius = defaults.object(forKey: PrefKey.blurRadius.rawValue) as? Double ?? 48
        self.dimAmount = defaults.object(forKey: PrefKey.dimAmount.rawValue) as? Double ?? 0.25
        self.customBackgroundPath = defaults.string(forKey: PrefKey.customBackgroundPath.rawValue) ?? ""
        self.showFrequentRow = defaults.object(forKey: PrefKey.showFrequentRow.rawValue) as? Bool ?? false
        let hoverRaw = defaults.string(forKey: PrefKey.folderHoverStyle.rawValue)
        self.folderHoverStyle = hoverRaw.flatMap(FolderHoverStyle.init(rawValue:)) ?? .layered
        self.animationSpeed = defaults.object(forKey: PrefKey.animationSpeed.rawValue) as? Double ?? 1.0

        let sortRaw = defaults.string(forKey: PrefKey.sortMode.rawValue)
        self.sortMode = sortRaw.flatMap(SortMode.init(rawValue:)) ?? .custom

        let dirRaw = defaults.string(forKey: PrefKey.sortDirection.rawValue)
        self.sortDirection = dirRaw.flatMap(SortDirection.init(rawValue:)) ?? .ascending

        let fpRaw = defaults.string(forKey: PrefKey.folderPlacement.rawValue)
        self.folderPlacement = fpRaw.flatMap(FolderPlacement.init(rawValue:)) ?? .beforeApps
        self.sortInsideFolders = defaults.object(forKey: PrefKey.sortInsideFolders.rawValue) as? Bool ?? true
        self.autoCategorizeNewApps = defaults.bool(forKey: PrefKey.autoCategorizeNewApps.rawValue)
        self.showNewAppBadges = defaults.object(forKey: PrefKey.showNewAppBadges.rawValue) as? Bool ?? true

        let scrRaw = defaults.string(forKey: PrefKey.targetScreen.rawValue)
        self.targetScreen = scrRaw.flatMap(TargetScreen.init(rawValue:)) ?? .cursor

        let idleRaw = defaults.object(forKey: PrefKey.idleReturnDelay.rawValue) as? Int
        self.idleReturnDelay = idleRaw.flatMap(IdleReturnDelay.init(rawValue:)) ?? .thirtySeconds

        self.clickEmptyToClose = defaults.object(forKey: PrefKey.clickEmptyToClose.rawValue) as? Bool ?? true
        self.hideDockWhenActive = defaults.object(forKey: PrefKey.hideDockWhenActive.rawValue) as? Bool ?? false
        self.avoidNotchArea = defaults.object(forKey: PrefKey.avoidNotchArea.rawValue) as? Bool ?? true
        self.showMenuBarIcon = defaults.object(forKey: PrefKey.showMenuBarIcon.rawValue) as? Bool ?? true
        self.showDockIcon = defaults.object(forKey: PrefKey.showDockIcon.rawValue) as? Bool ?? false
        self.showHiddenInSearch = defaults.object(forKey: PrefKey.showHiddenInSearch.rawValue) as? Bool ?? false

        if defaults.object(forKey: PrefKey.hotKeyCode.rawValue) != nil {
            self.hotKeyCode = UInt32(defaults.integer(forKey: PrefKey.hotKeyCode.rawValue))
            self.hotKeyModifiers = UInt32(defaults.integer(forKey: PrefKey.hotKeyModifiers.rawValue))
        } else {
            self.hotKeyCode = UInt32(kVK_Space)
            self.hotKeyModifiers = UInt32(optionKey)
        }

        self.enableF4Key = defaults.object(forKey: PrefKey.enableF4Key.rawValue) as? Bool ?? false
        let hcRaw = defaults.string(forKey: PrefKey.hotCorner.rawValue)
        self.hotCorner = hcRaw.flatMap(HotCorner.init(rawValue:)) ?? .off
        self.hotCornerModifiers = UInt(defaults.integer(forKey: PrefKey.hotCornerModifiers.rawValue))
        let legacyPinch = defaults.object(forKey: PrefKey.enablePinchGesture.rawValue) as? Bool ?? false
        if let pinchRaw = defaults.string(forKey: PrefKey.trackpadPinchMode.rawValue),
           let parsedPinch = TrackpadPinchMode(rawValue: pinchRaw) {
            self.trackpadPinchMode = parsedPinch
            self.enablePinchGesture = (parsedPinch != .off)
        } else {
            self.enablePinchGesture = legacyPinch
            self.trackpadPinchMode = legacyPinch ? .fourOrFiveFingers : .off
        }
        self.customScanPaths = defaults.stringArray(forKey: PrefKey.customScanPaths.rawValue) ?? []
        self.hasCompletedOnboarding = defaults.bool(forKey: PrefKey.hasCompletedOnboarding.rawValue)
    }

    func toBackupPreferences() -> BackupPreferences {
        BackupPreferences(
            displayMode: displayMode,
            rows: rows,
            columns: columns,
            iconSize: iconSize,
            labelFontSize: labelFontSize,
            showLabels: showLabels,
            backgroundStyle: backgroundStyle,
            blurRadius: blurRadius,
            dimAmount: dimAmount,
            showFrequentRow: showFrequentRow,
            sortMode: sortMode,
            sortDirection: sortDirection,
            folderPlacement: folderPlacement,
            sortInsideFolders: sortInsideFolders,
            targetScreen: targetScreen,
            idleReturnDelay: idleReturnDelay,
            clickEmptyToClose: clickEmptyToClose,
            showHiddenInSearch: showHiddenInSearch,
            animationSpeed: animationSpeed,
            hideDockWhenActive: hideDockWhenActive,
            avoidNotchArea: avoidNotchArea,
            folderHoverStyle: folderHoverStyle,
            autoCategorizeNewApps: autoCategorizeNewApps,
            showNewAppBadges: showNewAppBadges
        )
    }

    func applyBackupPreferences(_ backup: BackupPreferences) {
        displayMode = backup.displayMode
        rows = backup.rows
        columns = backup.columns
        iconSize = backup.iconSize
        labelFontSize = backup.labelFontSize
        showLabels = backup.showLabels
        backgroundStyle = backup.backgroundStyle
        blurRadius = backup.blurRadius
        dimAmount = backup.dimAmount
        showFrequentRow = backup.showFrequentRow
        sortMode = backup.sortMode
        sortDirection = backup.sortDirection
        folderPlacement = backup.folderPlacement
        sortInsideFolders = backup.sortInsideFolders
        targetScreen = backup.targetScreen
        idleReturnDelay = backup.idleReturnDelay
        clickEmptyToClose = backup.clickEmptyToClose
        showHiddenInSearch = backup.showHiddenInSearch
        if let speed = backup.animationSpeed { animationSpeed = speed }
        if let hide = backup.hideDockWhenActive { hideDockWhenActive = hide }
        if let avoid = backup.avoidNotchArea { avoidNotchArea = avoid }
        if let style = backup.folderHoverStyle { folderHoverStyle = style }
        if let enabled = backup.autoCategorizeNewApps { autoCategorizeNewApps = enabled }
        if let enabled = backup.showNewAppBadges { showNewAppBadges = enabled }
    }
}
