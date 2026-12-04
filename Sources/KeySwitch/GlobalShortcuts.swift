import Carbon
import KeySwitchCore

final class GlobalShortcuts {
    private var handler: EventHandlerRef?
    private var toggleRef: EventHotKeyRef?
    private var stopRef: EventHotKeyRef?
    private(set) var toggle: Shortcut?
    private let stop = Shortcut.defaultStop
    private let signature: OSType = 0x4B535752
    private var generation: UInt32 = 10
    private var toggleID: UInt32 = 0
    var onToggle: (() -> Void)?
    var onStop: (() -> Void)?
    var stopRegistered: Bool { stopRef != nil }
    var toggleRegistered: Bool { toggleRef != nil }

    private func install() -> Bool {
        if handler != nil { return true }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        return InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<GlobalShortcuts>.fromOpaque(context).takeUnretainedValue()
            var id = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard result == noErr, id.signature == owner.signature else { return OSStatus(eventNotHandledErr) }
            if id.id == 1 && owner.stopRef != nil { DispatchQueue.main.async { owner.onStop?() }; return noErr }
            if id.id == owner.toggleID && owner.toggleRef != nil { DispatchQueue.main.async { owner.onToggle?() }; return noErr }
            return OSStatus(eventNotHandledErr)
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr
    }

    func registerStop() -> Bool {
        if stopRegistered { return true }
        guard install() else { return false }
        return RegisterEventHotKey(stop.code, stop.carbonModifiers, EventHotKeyID(signature: signature, id: 1),
            GetApplicationEventTarget(), 0, &stopRef) == noErr && stopRef != nil
    }
    func bind(_ choice: Shortcut?) -> Bool {
        if choice == toggle && toggleRef != nil { return true }
        guard let choice else {
            if let toggleRef { UnregisterEventHotKey(toggleRef) }
            toggleRef = nil; toggle = nil; return true
        }
        guard choice.valid, choice != stop, install() else { return false }
        generation &+= 1
        var candidate: EventHotKeyRef?
        let result = RegisterEventHotKey(choice.code, choice.carbonModifiers,
            EventHotKeyID(signature: signature, id: generation), GetApplicationEventTarget(), 0, &candidate)
        guard result == noErr, let candidate else { return false }
        if let toggleRef { UnregisterEventHotKey(toggleRef) }
        toggleRef = candidate; toggleID = generation; toggle = choice
        return true
    }
    deinit {
        if let toggleRef { UnregisterEventHotKey(toggleRef) }
        if let stopRef { UnregisterEventHotKey(stopRef) }
        if let handler { RemoveEventHandler(handler) }
    }
}
