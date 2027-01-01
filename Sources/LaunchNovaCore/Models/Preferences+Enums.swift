import Foundation

/// 显示模式枚举
public enum DisplayMode: String, Codable, CaseIterable, Sendable {
    case fullScreenPaged
    case fullScreenScroll
    case window
}

/// 排序模式枚举
public enum SortMode: String, Codable, CaseIterable, Sendable {
    case custom
    case name
    case dateAdded
    case lastUsed
    case useCount
    case category
}

/// 排序方向枚举
public enum SortDirection: String, Codable, CaseIterable, Sendable {
    case ascending
    case descending
}

/// 文件夹位置枚举
public enum FolderPlacement: String, Codable, CaseIterable, Sendable {
    case beforeApps
    case afterApps
    case mixed
}

/// 启动台中未展开的文件夹图标悬停效果
public enum FolderHoverStyle: String, Codable, CaseIterable, Sendable {
    case minimal
    case layered
    case softGlow
}

/// 背景样式枚举
public enum BackgroundStyle: String, Codable, CaseIterable, Sendable {
    case blurredWallpaper
    case liquidGlass
    case vibrancy
    case solid
    case customImage
}

/// 目标屏幕枚举
public enum TargetScreen: String, Codable, CaseIterable, Sendable {
    case cursor
    case main
    case dock
}

/// 触发角位置枚举
public enum HotCorner: String, Codable, CaseIterable, Sendable {
    case off
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
}

/// 闲置后自动回到首页的延迟（秒，0 表示关闭）
public enum IdleReturnDelay: Int, Codable, CaseIterable, Sendable {
    case off = 0
    case fiveSeconds = 5
    case fifteenSeconds = 15
    case thirtySeconds = 30
    case oneMinute = 60
    case fiveMinutes = 300
}

/// 触控板多指捏合手势模式
public enum TrackpadPinchMode: String, Codable, CaseIterable, Sendable {
    case off
    case fourOrFiveFingers
    case fiveFingers
    case threeFingers
}

/// 偏好设置 UserDefaults 键名集中管理
public enum PrefKey: String, CaseIterable, Sendable {
    case displayMode = "ln.displayMode"
    case rows = "ln.rows"
    case columns = "ln.columns"
    case iconSize = "ln.iconSize"
    case labelFontSize = "ln.labelFontSize"
    case showLabels = "ln.showLabels"
    case backgroundStyle = "ln.backgroundStyle"
    case blurRadius = "ln.blurRadius"
    case dimAmount = "ln.dimAmount"
    case customBackgroundPath = "ln.customBackgroundPath"
    case showFrequentRow = "ln.showFrequentRow"
    case folderHoverStyle = "ln.folderHoverStyle"
    case animationSpeed = "ln.animationSpeed"
    case sortMode = "ln.sortMode"
    case sortDirection = "ln.sortDirection"
    case folderPlacement = "ln.folderPlacement"
    case sortInsideFolders = "ln.sortInsideFolders"
    case showNewAppBadges = "ln.showNewAppBadges"
    case autoCategorizeNewApps = "ln.autoCategorizeNewApps"
    case targetScreen = "ln.targetScreen"
    case idleReturnDelay = "ln.idleReturnDelay"
    case clickEmptyToClose = "ln.clickEmptyToClose"
    case hideDockWhenActive = "ln.hideDockWhenActive"
    case avoidNotchArea = "ln.avoidNotchArea"
    case showMenuBarIcon = "ln.showMenuBarIcon"
    case showDockIcon = "ln.showDockIcon"
    case showHiddenInSearch = "ln.showHiddenInSearch"
    case hotKeyCode = "ln.hotKeyCode"
    case hotKeyModifiers = "ln.hotKeyModifiers"
    case enableF4Key = "ln.enableF4Key"
    case hotCorner = "ln.hotCorner"
    case hotCornerModifiers = "ln.hotCornerModifiers"
    case enablePinchGesture = "ln.enablePinchGesture"
    case trackpadPinchMode = "ln.trackpadPinchMode"
    case customScanPaths = "ln.customScanPaths"
    case hasCompletedOnboarding = "ln.hasCompletedOnboarding"
}
