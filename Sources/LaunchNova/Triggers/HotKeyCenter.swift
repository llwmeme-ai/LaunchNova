import Foundation
import Carbon

/// 基于 Carbon RegisterEventHotKey 的零依赖全局快捷键管理器
@MainActor
final class HotKeyCenter {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var onTrigger: (@MainActor () -> Void)?

    private static let signature: OSType = 0x4C4E5641 // 'LNVA'
    private static let hotKeyIDValue: UInt32 = 1

    /// 注册全局快捷键（传入 Carbon keyCode 与 Carbon modifiers，例如 kVK_Space + optionKey）
    func register(keyCode: UInt32, modifiers: UInt32, onTrigger: @escaping @MainActor () -> Void) {
        unregister()
        self.onTrigger = onTrigger

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, eventRef, userData -> OSStatus in
            guard let userData, let eventRef else { return OSStatus(eventNotHandledErr) }
            var hkID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hkID
            )
            if status == noErr && hkID.signature == HotKeyCenter.signature && hkID.id == HotKeyCenter.hotKeyIDValue {
                let center = Unmanaged<HotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    center.fire()
                }
                return noErr
            }
            return OSStatus(eventNotHandledErr)
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )

        let hkID = EventHotKeyID(signature: Self.signature, id: Self.hotKeyIDValue)
        RegisterEventHotKey(
            keyCode,
            modifiers,
            hkID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }

    /// 注销快捷键
    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
        onTrigger = nil
    }

    private func fire() {
        onTrigger?()
    }
}
