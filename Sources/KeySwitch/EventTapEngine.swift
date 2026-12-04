import AppKit
import ApplicationServices
import CoreGraphics
import KeySwitchCore

struct ModifierSample {
    let kind: String
    let before: UInt16?
    let after: UInt16?
    let beforeFlags: UInt64
    let afterFlags: UInt64
    let pid: Int64
}

/// All methods and the CFRunLoop callback execute on the main thread.
final class EventTapEngine {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var guardState = TransitionGuard()
    private var transformer = EventTransformer(mapping: .apple)
    private(set) var active = false
    private(set) var inspecting = false
    private var sample: ModifierSample?
    private var changed = false
    var fault: ((String) -> Void)?
    var running: Bool { port.map { CFMachPortIsValid($0) && CGEvent.tapIsEnabled(tap: $0) } ?? false }

    // An active (modifying) session tap needs Accessibility. Input Monitoring
    // is checked independently; do not reject a working tap solely on its status.
    static var authorized: Bool { AXIsProcessTrusted() }
    static var inputMonitoring: Bool { CGPreflightListenEventAccess() }
    static func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
    static func requestInputMonitoring() { _ = CGRequestListenEventAccess() }

    func startIfNeeded() -> Bool {
        if running { return true }
        tearDown()
        guard Self.authorized else { return false }
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp,
            .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                return Unmanaged<EventTapEngine>.fromOpaque(context).takeUnretainedValue().receive(type, event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port); return false
        }
        self.port = port; self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        guard running else { tearDown(); return false }
        return true
    }

    func canChange() -> Bool {
        let flags = CGEventSource.flagsState(.combinedSessionState).rawValue
        return guardState.canChange(systemFlags: flags)
    }

    /// The caller checks quiescence before changing mode.
    func setActive(_ value: Bool, mapping: ModifierMapping) -> Bool {
        if value {
            guard startIfNeeded() else { return false }
            transformer.mapping = mapping
            active = true
        } else {
            active = false
            if !inspecting { tearDown() }
        }
        return true
    }

    func setInspecting(_ enabled: Bool) -> Bool {
        if enabled {
            guard startIfNeeded() else { return false }
            inspecting = true; sample = nil; changed = true
        } else {
            inspecting = false; sample = nil; changed = true
            if !active { tearDown() }
        }
        return true
    }

    func takeSample() -> ModifierSample? { changed = false; return sample }
    var hasSampleChange: Bool { changed }

    func failOpen(_ reason: String) {
        active = false; inspecting = false; sample = nil; changed = true
        tearDown()
        fault?(reason)
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent> {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Never resurrect the tap automatically while a chord could be in flight.
            active = false; inspecting = false; sample = nil; changed = true
            DispatchQueue.main.async { [weak self] in self?.failOpen("系统暂停事件转换，已回退默认模式。请释放所有修饰键后重试。") }
            return Unmanaged.passUnretained(event)
        }
        let kind: EventKind
        switch type {
        case .keyDown: kind = .down
        case .keyUp: kind = .up
        case .flagsChanged: kind = .modifier
        default: kind = .pointer
        }
        let input = InputEvent(kind: kind,
            code: kind == .pointer ? 0 : UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode)),
            flags: event.flags.rawValue)
        guardState.observe(input)
        let output = active ? transformer.transform(input) : input
        if active {
            if output.flags != input.flags { event.flags = CGEventFlags(rawValue: output.flags) }
            if output.code != input.code && kind != .pointer {
                event.setIntegerValueField(.keyboardEventKeycode, value: Int64(output.code))
            }
        }
        // Inspect modifier events only, never ordinary characters, typed text or history.
        if inspecting && (kind == .modifier || (kind != .pointer && Modifier.containing(input.code) != nil)) {
            sample = ModifierSample(kind: kind == .modifier ? "flagsChanged" : (kind == .down ? "keyDown" : "keyUp"),
                before: input.code, after: output.code, beforeFlags: input.flags,
                afterFlags: output.flags, pid: event.getIntegerValueField(.eventSourceUnixProcessID))
            changed = true
        }
        return Unmanaged.passUnretained(event)
    }

    private func tearDown() {
        if let port { CGEvent.tapEnable(tap: port, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        port = nil; source = nil; guardState.reset()
    }
    deinit { tearDown() }
}
