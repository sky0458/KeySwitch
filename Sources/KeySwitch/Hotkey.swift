import Carbon
import Foundation

struct HotkeyChoice {
    let label: String
    let code: UInt32
    let modifiers: UInt32

    static let choices: [HotkeyChoice] = [
        .init(label: "⌃⇧F12", code: UInt32(kVK_F12), modifiers: UInt32(controlKey | shiftKey)),
        .init(label: "⌃⇧F11", code: UInt32(kVK_F11), modifiers: UInt32(controlKey | shiftKey)),
        .init(label: "⌃⇧F10", code: UInt32(kVK_F10), modifiers: UInt32(controlKey | shiftKey)),
        .init(label: "⌃⇧F9", code: UInt32(kVK_F9), modifiers: UInt32(controlKey | shiftKey)),
        .init(label: "⌃⇧K", code: UInt32(kVK_ANSI_K), modifiers: UInt32(controlKey | shiftKey)),
        .init(label: "⌃⇧J", code: UInt32(kVK_ANSI_J), modifiers: UInt32(controlKey | shiftKey))
    ]
}

final class Hotkey {
    private var eventHandler: EventHandlerRef?
    private var registration: EventHotKeyRef?
    private var currentID: UInt32 = 0
    private var currentChoice: HotkeyChoice?
    private var serial: UInt32 = 0
    private let signature: OSType
    init(signature: OSType = 0x4B535754) { self.signature = signature }
    var action: (() -> Void)?
    var isRegistered: Bool { registration != nil }

    func install() -> OSStatus {
        if eventHandler != nil { return noErr }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        return InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<Hotkey>.fromOpaque(context).takeUnretainedValue()
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == owner.signature, id.id == owner.currentID,
                  owner.registration != nil else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async { owner.action?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
    }

    func bind(_ choice: HotkeyChoice?) -> OSStatus {
        guard let choice else {
            if let registration { UnregisterEventHotKey(registration) }
            registration = nil
            currentChoice = nil
            return noErr
        }
        if registration != nil, currentChoice?.code == choice.code, currentChoice?.modifiers == choice.modifiers { return noErr }
        let installStatus = install()
        guard installStatus == noErr else { return installStatus }
        serial &+= 1
        var newRef: EventHotKeyRef?
        let id = EventHotKeyID(signature: signature, id: serial)
        let status = RegisterEventHotKey(choice.code, choice.modifiers, id, GetApplicationEventTarget(), 0, &newRef)
        guard status == noErr, let newRef else { return status == noErr ? OSStatus(-1) : status }
        // A failed rebind leaves the old shortcut intact.
        if let registration { UnregisterEventHotKey(registration) }
        registration = newRef
        currentID = serial
        currentChoice = choice
        return noErr
    }

    deinit {
        if let registration { UnregisterEventHotKey(registration) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }
}
