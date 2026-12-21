import Foundation
import CoreGraphics
import LaunchNovaCore

/// 统一协调所有唤起方式（全局快捷键、触发角、F4 键、多指触控板实时跟手渐进手势）
@MainActor
final class TriggerCoordinator {
    let hotKeyCenter = HotKeyCenter()
    let hotCornerMonitor = HotCornerMonitor()
    let systemKeyTap = SystemKeyTap()

    private let preferences: PreferencesStore
    private let onToggle: @MainActor () -> Void

    init(
        preferences: PreferencesStore,
        isLauncherVisible: @escaping @MainActor () -> Bool,
        onToggle: @escaping @MainActor () -> Void,
        onGestureBegan: @escaping @MainActor (_ opening: Bool) -> Void,
        onGestureProgress: @escaping @MainActor (_ progress: CGFloat) -> Void,
        onGestureEnded: @escaping @MainActor (_ shouldStayOpen: Bool) -> Void
    ) {
        self.preferences = preferences
        self.onToggle = onToggle

        systemKeyTap.isLauncherVisible = isLauncherVisible
        systemKeyTap.onToggle = onToggle
        systemKeyTap.onGestureBegan = onGestureBegan
        systemKeyTap.onGestureProgress = onGestureProgress
        systemKeyTap.onGestureEnded = onGestureEnded
    }

    func applyAll() {
        hotKeyCenter.register(
            keyCode: preferences.hotKeyCode,
            modifiers: preferences.hotKeyModifiers,
            onTrigger: onToggle
        )
        hotCornerMonitor.configure(
            corner: preferences.hotCorner,
            modifiersRaw: preferences.hotCornerModifiers,
            onTrigger: onToggle
        )
        systemKeyTap.update(
            enableF4: preferences.enableF4Key,
            pinchMode: preferences.trackpadPinchMode,
            probing: systemKeyTap.isProbing
        )
    }

    func stopAll() {
        hotKeyCenter.unregister()
        hotCornerMonitor.stop()
        systemKeyTap.stop()
    }
}
