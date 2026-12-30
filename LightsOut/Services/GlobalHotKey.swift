//
//  GlobalHotKey.swift
//  LightsOut

import Carbon.HIToolbox

/// A system-wide keyboard shortcut. Works without the Accessibility permission, also in the sandbox.
class GlobalHotKey {
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private let action: () -> Void
    
    /// Returns nil if the shortcut cannot be registered.
    init?(keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        self.action = action
        
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handlerStatus = InstallEventHandler(GetApplicationEventTarget(), { _, _, userInfo in
            guard let userInfo else { return OSStatus(eventNotHandledErr) }
            Unmanaged<GlobalHotKey>.fromOpaque(userInfo).takeUnretainedValue().action()
            return noErr
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        guard handlerStatus == noErr else { return nil }
        
        let id = EventHotKeyID(signature: 0x4C4F5554, id: 1) // "LOUT"
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &hotKey)
        guard status == noErr else { return nil }
    }
    
    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }
}
