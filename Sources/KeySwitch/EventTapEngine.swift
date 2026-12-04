import AppKit
import ApplicationServices
import CoreGraphics
import KeySwitchCore

enum TapPosition: String, CaseIterable, Identifiable {
    case annotatedTail, sessionTail, sessionHead
    var id: String { rawValue }
    var title: String {
        switch self {
        case .annotatedTail: return "应用投递层（远程兼容）"
        case .sessionTail: return "会话入口末端"
        case .sessionHead: return "会话入口前端（旧版）"
        }
    }
    var location: CGEventTapLocation { self == .annotatedTail ? .cgAnnotatedSessionEventTap : .cgSessionEventTap }
    var placement: CGEventTapPlacement { self == .sessionHead ? .headInsertEventTap : .tailAppendEventTap }
}

struct TapStatistics: Equatable {
    var keyboard = 0
    var modifiers = 0
    var converted = 0
    var combinations = 0
    var lastBefore: UInt64?
    var lastAfter: UInt64?
}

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
    private(set) var statistics = TapStatistics()
    private var position: TapPosition?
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

    func startIfNeeded(position: TapPosition) -> Bool {
        if running { return self.position == position }
        tearDown()
        guard Self.authorized else { return false }
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp,
            .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: position.location, place: position.placement,
            options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                return Unmanaged<EventTapEngine>.fromOpaque(context).takeUnretainedValue().receive(type, event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMachPortInvalidate(port); return false
        }
        self.port = port; self.source = source; self.position = position
        statistics = TapStatistics()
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
    func setActive(_ value: Bool, mapping: ModifierMapping, position: TapPosition) -> Bool {
        if value {
            guard startIfNeeded(position: position) else { return false }
            transformer.mapping = mapping
            statistics = TapStatistics()
            active = true
        } else {
            active = false
            if !inspecting { tearDown() }
        }
        return true
    }

    func setInspecting(_ enabled: Bool, position: TapPosition) -> Bool {
        if enabled {
            guard startIfNeeded(position: position) else { return false }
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
        // Counts and flags only; ordinary key codes and text are never retained.
        if kind != .pointer {
            statistics.keyboard += 1
            let modifier = kind == .modifier || Modifier.containing(input.code) != nil
            if modifier { statistics.modifiers += 1 }
            if input != output { statistics.converted += 1 }
            let combo = !modifier && (input.flags | output.flags) & TransitionGuard.momentaryMask != 0
            if combo {
                statistics.combinations += 1
                statistics.lastBefore = input.flags
                statistics.lastAfter = output.flags
            }
            if inspecting && (modifier || combo) {
                sample = ModifierSample(kind: modifier ? (kind == .modifier ? "flagsChanged" : (kind == .down ? "modifierDown" : "modifierUp")) : "组合键（仅 flags）",
                    before: modifier ? input.code : nil, after: modifier ? output.code : nil,
                    beforeFlags: input.flags, afterFlags: output.flags, pid: event.getIntegerValueField(.eventSourceUnixProcessID))
                changed = true
            }
        }
        return Unmanaged.passUnretained(event)
    }

    private func tearDown() {
        if let port { CGEvent.tapEnable(tap: port, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        port = nil; source = nil; position = nil; guardState.reset()
    }
    deinit { tearDown() }
}
