import AppKit
import LaunchNovaCore

/// 触发角监控器：每 50ms 轮询鼠标与修饰键，进入屏幕角落 2pt 内停留 150ms 后触发，离开角落才重新启用
@MainActor
final class HotCornerMonitor {
    private var timer: Timer?
    private var corner: HotCorner = .off
    private var requiredModifiers: NSEvent.ModifierFlags = []
    private var onTrigger: (@MainActor () -> Void)?

    private var enteredCornerAt: Date?
    private var didTriggerWhileInCorner = false

    func configure(corner: HotCorner, modifiersRaw: UInt, onTrigger: @escaping @MainActor () -> Void) {
        stop()
        self.corner = corner
        self.requiredModifiers = NSEvent.ModifierFlags(rawValue: modifiersRaw)
            .intersection([.command, .option, .control, .shift])
        self.onTrigger = onTrigger

        guard corner != .off else { return }

        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.poll()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        enteredCornerAt = nil
        didTriggerWhileInCorner = false
    }

    /// 检测所选角落是否与系统 Dock 的触发角设置冲突（仅在不配修饰键时冲突）
    static func conflictsWithSystemHotCorner(_ corner: HotCorner, modifiersRaw: UInt) -> Bool {
        guard corner != .off else { return false }
        let mods = NSEvent.ModifierFlags(rawValue: modifiersRaw).intersection([.command, .option, .control, .shift])
        guard mods.isEmpty else { return false }

        guard let dockDefaults = UserDefaults(suiteName: "com.apple.dock") else { return false }
        let key: String
        switch corner {
        case .topLeft: key = "wvous-tl-corner"
        case .topRight: key = "wvous-tr-corner"
        case .bottomLeft: key = "wvous-bl-corner"
        case .bottomRight: key = "wvous-br-corner"
        case .off: return false
        }
        let sysValue = dockDefaults.integer(forKey: key)
        // 0 或 1 代表系统未设置动作
        return sysValue > 1
    }

    private func poll() {
        guard corner != .off else { return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else {
            return
        }

        let f = screen.frame
        let tol: CGFloat = 2.5
        let inCorner: Bool
        switch corner {
        case .topLeft:
            inCorner = (mouse.x <= f.minX + tol) && (mouse.y >= f.maxY - tol)
        case .topRight:
            inCorner = (mouse.x >= f.maxX - tol) && (mouse.y >= f.maxY - tol)
        case .bottomLeft:
            inCorner = (mouse.x <= f.minX + tol) && (mouse.y <= f.minY + tol)
        case .bottomRight:
            inCorner = (mouse.x >= f.maxX - tol) && (mouse.y <= f.minY + tol)
        case .off:
            inCorner = false
        }

        guard inCorner else {
            enteredCornerAt = nil
            didTriggerWhileInCorner = false
            return
        }

        let currentMods = NSEvent.modifierFlags.intersection([.command, .option, .control, .shift])
        guard currentMods == requiredModifiers else {
            enteredCornerAt = nil
            return
        }

        if didTriggerWhileInCorner { return }

        if let entered = enteredCornerAt {
            if Date().timeIntervalSince(entered) >= 0.15 {
                didTriggerWhileInCorner = true
                onTrigger?()
            }
        } else {
            enteredCornerAt = Date()
        }
    }
}
