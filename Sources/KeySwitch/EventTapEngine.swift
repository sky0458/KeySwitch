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
    var postedEdges = 0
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
    private var sequence = ModifierSequence(mapping: .apple)
    private var replay = true
    private let replayMarker = Int64.random(in: 1...Int64.max)
    private let replaySource = CGEventSource(stateID: .privateState)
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
    func setActive(_ value: Bool, mapping: ModifierMapping, position: TapPosition, replay: Bool = true) -> Bool {
        if value {
            guard startIfNeeded(position: position) else { return false }
            transformer.mapping = mapping
            sequence = ModifierSequence(mapping: mapping)
            self.replay = replay
            statistics = TapStatistics()
            active = true
        } else {
            releaseReplayModifiers()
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
        releaseReplayModifiers()
        active = false; inspecting = false; sample = nil; changed = true
        tearDown()
        fault?(reason)
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Never resurrect the tap automatically while a chord could be in flight.
            active = false; inspecting = false; sample = nil; changed = true
            DispatchQueue.main.async { [weak self] in self?.failOpen("系统暂停事件转换，已回退默认模式。请释放所有修饰键后重试。") }
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.eventSourceUserData) == replayMarker { return Unmanaged.passUnretained(event) }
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
        var output = active ? transformer.transform(input) : input
        var suppress = false
        if active && replay {
            let plan = sequence.process(input)
            if let tail = plan.last { output = tail }
            // Avoid reposting unaffected events (ordinary text, Shift, etc.).
            // A plan containing a generated edge must retain its ordering.
            if plan == [input] {
                output = input
            } else {
                for step in plan where step.kind == .modifier { postModifier(step) }
                if kind == .pointer {
                    event.flags = CGEventFlags(rawValue: output.flags)
                } else {
                    // Replay affected keyboard events in the same source state as their edges.
                    if let step = plan.last, step.kind != .modifier {
                        event.setSource(replaySource)
                        event.flags = CGEventFlags(rawValue: step.flags)
                        event.setIntegerValueField(.eventSourceUserData, value: replayMarker)
                        event.post(tap: .cghidEventTap)
                    }
                    suppress = true
                }
            }
        } else if active {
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
        return suppress ? nil : Unmanaged.passUnretained(event)
    }

    private func postModifier(_ step: InputEvent) {
        let down: Bool
        if let m = Modifier.containing(step.code) {
            down = step.flags & (step.code == m.left ? m.leftFlag : m.rightFlag) != 0
        } else {
            down = step.flags & 0x20000 != 0
        }
        guard let event = CGEvent(keyboardEventSource: replaySource, virtualKey: step.code, keyDown: down) else { return }
        event.type = .flagsChanged
        event.flags = CGEventFlags(rawValue: step.flags)
        event.setIntegerValueField(.eventSourceUserData, value: replayMarker)
        event.post(tap: .cghidEventTap)
        statistics.postedEdges += 1
    }

    private func releaseReplayModifiers() {
        guard replay else { return }
        for step in sequence.releaseAll() { postModifier(step) }
    }

    private func tearDown() {
        if let port { CGEvent.tapEnable(tap: port, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        port = nil; source = nil; position = nil; guardState.reset()
    }
    deinit { tearDown() }
}
