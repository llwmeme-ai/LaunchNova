import AppKit
import CoreGraphics
import LaunchNovaCore

/// 基于 CGEventTap 的系统 F4 键、多指触控板实时跟手渐进展开/收起手势引擎与探测器
@MainActor
final class SystemKeyTap {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var permissionRetryTimer: Timer?
    private var gestureEndWatchdog: Timer?

    var enableF4Key: Bool = false
    var pinchMode: TrackpadPinchMode = .off
    var isProbing: Bool = false

    /// 状态与交互式跟手回调
    var isLauncherVisible: (@MainActor () -> Bool)?
    var onToggle: (@MainActor () -> Void)?
    var onGestureBegan: (@MainActor (_ opening: Bool) -> Void)?
    var onGestureProgress: (@MainActor (_ progress: CGFloat) -> Void)?
    var onGestureEnded: (@MainActor (_ shouldStayOpen: Bool) -> Void)?
    var onProbeMessage: (@MainActor (String) -> Void)?

    var isTapActive: Bool {
        eventTap != nil
    }

    // 交互式多指手势追踪状态
    private enum GesturePhase {
        case idle
        case tracking
        case interactive(opening: Bool, closeByPinchIn: Bool)
    }

    private var phase: GesturePhase = .idle
    private var anchorSpread: CGFloat = 0
    private var anchorCentroid: CGPoint = .zero
    private var startedWhileOpen: Bool = false
    private var peakFingerCount: Int = 0
    private var lastTouchTime: Date = .distantPast
    private var lastProgress: CGFloat = 0
    private var progressVelocity: CGFloat = 0
    private var lastFrameTime: Date = .distantPast
    private var lastCompletedAt: Date = .distantPast

    /// 触控板归一化跨度的全行程距离（从自然张开约 0.27 捏拢至 0.13 约 0.14）
    private let fullTravelSpread: CGFloat = 0.135
    /// 启动跟手过渡前的最小净聚散死区（防四指左右切桌面误触）
    private let activationDeadzone: CGFloat = 0.015

    func update(enableF4: Bool, pinchMode: TrackpadPinchMode, probing: Bool = false) {
        self.enableF4Key = enableF4
        self.pinchMode = pinchMode
        self.isProbing = probing

        if enableF4 || pinchMode != .off || probing {
            startIfNeeded()
        } else {
            stop()
        }
    }

    func stop() {
        permissionRetryTimer?.invalidate()
        permissionRetryTimer = nil
        gestureEndWatchdog?.invalidate()
        gestureEndWatchdog = nil
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        cancelInteractiveIfNeeded()
    }

    /// 处理单帧触控板多指原始事件（同时供 CGEventTap 与本地窗口监听复用）
    @discardableResult
    func processGestureNSEvent(_ nsEvent: NSEvent) -> Bool {
        guard pinchMode != .off || isProbing else { return false }
        let indirectTouches = nsEvent.touches(matching: .touching, in: nil).filter { $0.type == .indirect }
        let count = indirectTouches.count
        let now = Date()

        // 手指离开或降至 2 指以下 -> 结束当前交互手势并按进度与速度弹性吸附/回弹
        if count < 3 {
            finishCurrentGestureIfNeeded()
            return false
        }

        let (centroid, spread) = computeGeometry(of: indirectTouches)
        if isProbing {
            onProbeMessage?("触控板：\(count) 指 · 跨度=\(String(format: "%.3f", spread))")
        }

        guard matchesFingerMode(count: count, peak: max(peakFingerCount, count)) else {
            return false
        }

        // 若上一轮刚结束不久，极短防抖避免残余抬手帧重触发
        if case .idle = phase, now.timeIntervalSince(lastCompletedAt) < 0.22 {
            return false
        }

        // 若与上一帧间隔过长，重置追踪
        if now.timeIntervalSince(lastTouchTime) > 0.30 {
            finishCurrentGestureIfNeeded()
        }

        peakFingerCount = max(peakFingerCount, count)
        lastTouchTime = now
        armEndWatchdog()

        switch phase {
        case .idle:
            anchorSpread = spread
            anchorCentroid = centroid
            startedWhileOpen = isLauncherVisible?() ?? false
            lastProgress = startedWhileOpen ? 1.0 : 0.0
            progressVelocity = 0
            lastFrameTime = now
            phase = .tracking
            return false

        case .tracking:
            let spreadDelta = spread - anchorSpread
            let absDelta = abs(spreadDelta)
            let centroidShift = hypot(centroid.x - anchorCentroid.x, centroid.y - anchorCentroid.y)

            // 必须是明显的径向聚散，而不是四指平行滑动切换桌面/调度中心
            guard absDelta >= activationDeadzone, absDelta >= centroidShift * 0.40 else {
                return false
            }

            if !startedWhileOpen {
                // 未打开时：仅响应收拢捏合（spread 减小）进入跟手打开
                guard spreadDelta < 0 else { return false }
                // 以突破死区瞬间作为起点微调锚点，保证从 0% 丝滑无跳变起步
                anchorSpread = spread
                phase = .interactive(opening: true, closeByPinchIn: false)
                lastProgress = 0.0
                lastFrameTime = now
                onGestureBegan?(true)
                onGestureProgress?(0.01)
                return true
            } else {
                // 已打开时：张开（spread 增大）或 再次收拢（spread 减小）均可跟手渐隐关闭
                let closeByPinchIn = (spreadDelta < 0)
                anchorSpread = spread
                phase = .interactive(opening: false, closeByPinchIn: closeByPinchIn)
                lastProgress = 1.0
                lastFrameTime = now
                onGestureBegan?(false)
                onGestureProgress?(0.99)
                return true
            }

        case .interactive(let opening, let closeByPinchIn):
            let dt = max(0.004, now.timeIntervalSince(lastFrameTime))
            let rawProgress: CGFloat

            if opening {
                // 捏合越紧，progress 从 0.0 -> 1.0；若中途手指向外张开，progress 实时退回 0.0
                rawProgress = (anchorSpread - spread) / fullTravelSpread
            } else if closeByPinchIn {
                // 收拢关闭：越捏合 progress 从 1.0 -> 0.0
                rawProgress = 1.0 - ((anchorSpread - spread) / fullTravelSpread)
            } else {
                // 张开关闭：越张开 progress 从 1.0 -> 0.0；若中途反悔重新捏合，progress 实时回涨 1.0
                rawProgress = 1.0 - ((spread - anchorSpread) / fullTravelSpread)
            }

            let clamped = min(max(rawProgress, 0.0), 1.0)
            // 一阶指数平滑消除触控板传感微小抖动，同时保留瞬时速度用于松手惯性判定
            let smoothed = lastProgress + (clamped - lastProgress) * 0.55
            let instantVel = (smoothed - lastProgress) / CGFloat(dt)
            progressVelocity = progressVelocity * 0.5 + instantVel * 0.5
            lastProgress = smoothed
            lastFrameTime = now

            onGestureProgress?(smoothed)
            return true
        }
    }

    // MARK: - 手势收尾与兜底看门狗

    private func armEndWatchdog() {
        gestureEndWatchdog?.invalidate()
        let timer = Timer(timeInterval: 0.16, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.finishCurrentGestureIfNeeded()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        gestureEndWatchdog = timer
    }

    private func finishCurrentGestureIfNeeded() {
        gestureEndWatchdog?.invalidate()
        gestureEndWatchdog = nil

        switch phase {
        case .idle:
            break
        case .tracking:
            resetState()
        case .interactive(let opening, _):
            let shouldStayOpen: Bool
            if opening {
                // 打开中：进度超过 36% 或松手瞬间仍在快速向打开方向捏合 -> 吸附完全打开；否则弹性回缩关闭
                shouldStayOpen = (lastProgress >= 0.36) || (progressVelocity > 0.45 && lastProgress > 0.12)
            } else {
                // 关闭中：进度降到 64% 以下或松手瞬间仍在快速向关闭方向张开/收拢 -> 彻底关闭；否则弹性回弹保持打开
                let shouldClose = (lastProgress <= 0.64) || (progressVelocity < -0.45 && lastProgress < 0.88)
                shouldStayOpen = !shouldClose
            }
            lastCompletedAt = Date()
            resetState()
            onGestureEnded?(shouldStayOpen)
        }
    }

    private func cancelInteractiveIfNeeded() {
        if case .interactive = phase {
            let currentOpen = isLauncherVisible?() ?? false
            resetState()
            onGestureEnded?(currentOpen)
        } else {
            resetState()
        }
    }

    private func resetState() {
        phase = .idle
        anchorSpread = 0
        anchorCentroid = .zero
        peakFingerCount = 0
        progressVelocity = 0
    }

    // MARK: - CGEventTap 生命周期

    private func startIfNeeded() {
        guard eventTap == nil else {
            permissionRetryTimer?.invalidate()
            permissionRetryTimer = nil
            return
        }

        guard PermissionCenter.isAccessibilityGranted(prompt: false) else {
            schedulePermissionRetry()
            return
        }

        var mask: CGEventMask = 0
        mask |= (1 << CGEventType.keyDown.rawValue)
        mask |= (1 << CGEventType.keyUp.rawValue)
        mask |= (1 << 14) // NX_SYSDEFINED
        mask |= (1 << 29) // NSEventTypeGesture
        mask |= (1 << 30) // NSEventTypeMagnify

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<SystemKeyTap>.fromOpaque(userInfo).takeUnretainedValue()
            return tap.handleCGEvent(type: type, event: event)
        }

        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: refcon
        ) else {
            schedulePermissionRetry()
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)

        self.eventTap = port
        self.runLoopSource = source
        permissionRetryTimer?.invalidate()
        permissionRetryTimer = nil
    }

    private func schedulePermissionRetry() {
        guard permissionRetryTimer == nil else { return }
        let t = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.enableF4Key || self.pinchMode != .off || self.isProbing {
                    self.startIfNeeded()
                } else {
                    self.permissionRetryTimer?.invalidate()
                    self.permissionRetryTimer = nil
                }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        permissionRetryTimer = t
    }

    private func handleCGEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        if type == .keyDown || type == .keyUp {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if isProbing && type == .keyDown {
                onProbeMessage?("keyDown keyCode=\(keyCode) flags=\(event.flags.rawValue)")
            }
            if enableF4Key && keyCode == 131 {
                if type == .keyDown {
                    onToggle?()
                }
                return nil
            }
            return Unmanaged.passUnretained(event)
        }

        if type.rawValue == 14 {
            if let nsEvent = NSEvent(cgEvent: event), nsEvent.subtype.rawValue == 8 {
                let data1 = nsEvent.data1
                let keyCode = (data1 & 0xFFFF0000) >> 16
                let keyFlags = data1 & 0x0000FFFF
                let isKeyDown = ((keyFlags & 0xFF00) >> 8) == 0x0A
                if isProbing && isKeyDown {
                    onProbeMessage?("systemDefined keyCode=\(keyCode) data1=0x\(String(data1, radix: 16))")
                }
            }
            return Unmanaged.passUnretained(event)
        }

        if type.rawValue == 29 {
            if let nsEvent = NSEvent(cgEvent: event) {
                if processGestureNSEvent(nsEvent) {
                    return nil
                }
            }
            return Unmanaged.passUnretained(event)
        }

        return Unmanaged.passUnretained(event)
    }

    private func matchesFingerMode(count: Int, peak: Int) -> Bool {
        switch pinchMode {
        case .off: return false
        case .threeFingers: return count == 3 && peak <= 3
        case .fourOrFiveFingers: return count >= 4
        case .fiveFingers: return count >= 5
        }
    }

    private func computeGeometry(of touches: Set<NSTouch>) -> (centroid: CGPoint, spread: CGFloat) {
        guard !touches.isEmpty else { return (.zero, 0) }
        var sumX: CGFloat = 0
        var sumY: CGFloat = 0
        for t in touches {
            sumX += t.normalizedPosition.x
            sumY += t.normalizedPosition.y
        }
        let n = CGFloat(touches.count)
        let cx = sumX / n
        let cy = sumY / n
        var totalDist: CGFloat = 0
        for t in touches {
            totalDist += hypot(t.normalizedPosition.x - cx, t.normalizedPosition.y - cy)
        }
        return (CGPoint(x: cx, y: cy), totalDist / n)
    }
}
