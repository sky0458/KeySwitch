import AppKit
import Carbon
import CoreGraphics
import Combine
import HIDBridge
import KeySwitchCore
import ServiceManagement

final class AppCoordinator: ObservableObject {
    private static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/KeySwitch")
    private let backend = HIDBackend()
    private let store = ConfigurationStore(url: AppCoordinator.root.appendingPathComponent("configuration.json"))
    private let bindingsURL = AppCoordinator.root.appendingPathComponent("bindings.json")
    private lazy var bindings = LocalBindings.load(bindingsURL)
    private lazy var recovery = MultiRecovery(directory: Self.root.appendingPathComponent("transactions"),
        legacy: Self.root.appendingPathComponent("recovery.json"), backend: backend, boot: { KSBootID() })
    private let toggleKey = Hotkey()
    private let restoreKey = Hotkey(signature: 0x4B535752)
    private let diagnostics = Diagnostics()
    private lazy var observer = DeviceObserver { [weak self] in self?.refresh() }
    private var desired = Set<UUID>()
    private var owned = Set<UInt64>()
    private var resolved: [UUID: UInt64] = [:]
    private var pendingRefresh = false
    private var blocked = false
    private var starting = true
    @Published private(set) var config = Configuration()
    @Published private(set) var keyboards: [Keyboard] = []
    @Published private(set) var states: [UUID: DeviceMappingState] = [:]
    @Published private(set) var message = "默认映射 · 未修改系统"
    @Published private(set) var busy = false
    @Published private(set) var permission = false
    @Published private(set) var loginStatus = SMAppService.mainApp.status
    @Published private(set) var unresolved = false
    @Published private(set) var toggleRegistered = false
    @Published private(set) var restoreRegistered = false
    @Published private(set) var observing = false

    var target: SavedDevice? { config.devices.first { $0.id == config.target } }
    var targetState: DeviceMappingState { target.map { states[$0.id] ?? .offline } ?? .original }
    var connected: Bool { config.target.flatMap { resolved[$0] } != nil }
    var canApply: Bool { !blocked && permission && connected && !busy && !starting && targetState == .original }
    var canEdit: Bool { !blocked && !busy && !starting }
    var statusText: String {
        if busy { return "…" }
        if blocked || unresolved || !permission || states.values.contains(.error) { return "!" }
        let online = Set(states.values.filter { $0 != .offline }.map(\.rawValue))
        if online.count > 1 { return "MIX" }
        return targetState.rawValue
    }
    var tooltip: String { "\(target?.identity.name ?? "未选择目标键盘") · \(targetState.rawValue) · \(toggleRegistered ? (config.toggleShortcut?.label ?? "无快捷键") : "未注册快捷键")\n\(message)" }

    func start() {
        do {
            if let previous = try store.load() { config = previous }
            else {
                var initial = Configuration()
                let prefs = UserDefaults.standard
                let left = prefs.object(forKey: "left") as? Bool ?? true
                let right = prefs.object(forKey: "right") as? Bool ?? true
                initial.profiles = [.apple(left: left || !right, right: right)]
                if let i = prefs.object(forKey: "hotkeyIndex") as? Int {
                    initial.toggleShortcut = HotkeyChoice.choices.indices.contains(i) ?
                        Shortcut(code: HotkeyChoice.choices[i].code, modifiers: HotkeyChoice.choices[i].modifiers,
                                 label: HotkeyChoice.choices[i].label) : nil
                    if initial.toggleShortcut?.code == initial.restoreShortcut?.code &&
                        initial.toggleShortcut?.modifiers == initial.restoreShortcut?.modifiers { initial.restoreShortcut = nil }
                }
                try store.save(initial); config = initial
            }
        } catch { blocked = true; report("配置读取失败；禁止应用新映射", error) }
        diagnostics.debug = config.debugLogging
        toggleKey.action = { [weak self] in self?.toggle() }
        restoreKey.action = { [weak self] in self?.restoreAll() }
        if !bind(toggleKey, config.toggleShortcut) { message = "切换快捷键注册失败" }
        if !bind(restoreKey, config.restoreShortcut) { message = "恢复快捷键注册失败" }
        syncHotkeys()
        do {
            try recovery.migrate()
            let hadJournal = !(try recovery.ids()).isEmpty
            if hadJournal {
                whenReleased { [weak self] in
                    guard let self else { return }
                    self.restoreAllNow()
                    self.starting = false
                    self.refresh()
                }
            } else {
                starting = false
                if !blocked && config.restoreOnLaunch { desired = Set(config.devices.filter { $0.lastActive && !$0.identity.builtIn }.map(\.id)) }
                refresh(allowStartup: !desired.isEmpty)
            }
        } catch { blocked = true; starting = false; report("旧恢复记录迁移失败；禁止新映射", error); refresh() }
        observing = observer.start()
        diagnostics.log("Application started; observer=\(observing)")
    }

    func refresh(allowStartup: Bool = false) {
        if busy { pendingRefresh = true; return }
        loginStatus = SMAppService.mainApp.status
        permission = KSHasInputPermission()
        if !permission {
            observing = false
            keyboards = []; resolved = [:]; states = Dictionary(uniqueKeysWithValues: config.devices.map { ($0.id, .error) })
            message = "请授权输入监控"; return
        }
        let previouslyObserving = observing
        observing = observer.start()
        if previouslyObserving && !observing { diagnostics.log("Device observer unavailable", level: "WARN") }
        let old = resolved
        do {
            let snapshot = try backend.keyboards()
            keyboards = snapshot
            diagnostics.log("Device snapshot count=\(snapshot.count)", level: "DEBUG")
            let online = Set(snapshot.map(\.id))
            var next: [UUID: UInt64] = [:]
            var claimed = Set<UInt64>()
            // Preserve explicitly confirmed boot-scoped services only when the identity still agrees.
            for saved in config.devices {
                if let id = bindings.ids[saved.id], let k = snapshot.first(where: { $0.id == id }),
                   k.identity == saved.identity, !claimed.contains(id) {
                    next[saved.id] = id; claimed.insert(id)
                }
            }
            for saved in config.devices where next[saved.id] == nil {
                if let k = DeviceMatcher.unique(saved.identity, among: snapshot, saved: config.devices.map(\.identity)),
                   !claimed.contains(k.id) {
                    next[saved.id] = k.id; claimed.insert(k.id)
                }
            }
            resolved = next
            // Registry absence is independently verified; an enumeration/read error alone is never proof.
            let journalIDs = try recovery.ids()
            for id in journalIDs where !online.contains(id) {
                if KSRegistryServiceAbsent(id) {
                    do { try recovery.retireRemovedService(id, confirmedRemoved: true); owned.remove(id) }
                    catch { report("清理已移除服务失败", error) }
                }
            }
            var newStates: [UUID: DeviceMappingState] = [:]
            for saved in config.devices {
                guard let id = next[saved.id] else { newStates[saved.id] = .offline; continue }
                do {
                    if let _ = try recovery.record(id) {
                        guard owned.contains(id), try recovery.isApplied(id) else { newStates[saved.id] = .error; continue }
                        newStates[saved.id] = saved.profileID == Profile.appleID ? .apple : .custom
                    } else { newStates[saved.id] = .original }
                } catch { newStates[saved.id] = .error; report("设备映射校验失败 #\(id)", error) }
            }
            states = newStates
            unresolved = try recovery.ids().contains { !owned.contains($0) || !online.contains($0) }
            if old != next { diagnostics.log("Device bindings changed; online=\(snapshot.count), matched=\(next.count)") }
            guard !starting, !blocked else { return }
            let candidates = config.devices.filter { saved in
                guard desired.contains(saved.id), let id = next[saved.id], states[saved.id] == .original, !saved.identity.builtIn else { return false }
                return allowStartup || (saved.autoReconnect && old[saved.id] != id)
            }
            if !candidates.isEmpty {
                whenReleased { [weak self] in
                    guard let self else { return }
                    for d in candidates { self.applyNow(d.id) }
                    self.refresh()
                }
            }
        } catch {
            unresolved = true; report("设备枚举或事务读取失败", error)
            resolved = [:]; states = Dictionary(uniqueKeysWithValues: config.devices.map { ($0.id, .error) })
        }
    }

    func select(_ id: UUID) { update { $0.target = id } }

    /// Explicit confirmation from the device menu; no HID changes here.
    func bindDevice(_ keyboard: Keyboard, to existing: UUID? = nil) {
        guard canEdit, keyboards.contains(keyboard), let boot = KSBootID(), !boot.isEmpty else { return }
        if let bound = resolved.first(where: { $0.value == keyboard.id }), bound.key != existing {
            if existing == nil { select(bound.key) } else { message = "该服务已绑定到其他设备" }
            return
        }
        var next = config
        let id: UUID
        if let existing, let i = next.devices.firstIndex(where: { $0.id == existing }) {
            guard resolved[existing] == nil, !desired.contains(existing) || states[existing] == .offline else { return }
            id = existing; next.devices[i].identity = keyboard.identity
            // Rebinding is confirmation of identity, not permission to write.
            next.devices[i].lastActive = false
            next.devices[i].autoReconnect = false
        } else {
            let saved = SavedDevice(identity: keyboard.identity)
            id = saved.id; next.devices.append(saved)
        }
        next.target = id
        var local = bindings
        local.boot = boot; local.ids[id] = keyboard.id
        do {
            try store.save(next)
            do { try local.save(bindingsURL) }
            catch {
                do { try store.save(config) }
                catch { blocked = true; diagnostics.log("Device configuration rollback failed", level: "ERROR") }
                throw error
            }
            bindings = local; config = next; desired.remove(id)
            diagnostics.log("Device explicitly bound #\(keyboard.id)")
            message = "已选择目标键盘"
            refresh()
        } catch { report("设备绑定保存失败", error) }
    }

    func update(_ change: (inout Configuration) -> Void) {
        guard canEdit else { return }
        var next = config; change(&next)
        do { try store.save(next); config = next; diagnostics.debug = next.debugLogging }
        catch { report("配置保存失败", error) }
    }

    func setProfile(_ profile: UUID, for id: UUID) {
        guard canEdit, let d = config.devices.first(where: { $0.id == id }), d.profileID != profile,
              config.profiles.contains(where: { $0.id == profile }) else { return }
        // Restore using the existing journal before changing profile metadata.
        if states[id] == .apple || states[id] == .custom {
            guard let service = resolved[id] else { return }
            whenReleased { [weak self] in
                guard let self else { return }
                do {
                    try self.recovery.restore(service); self.owned.remove(service)
                    self.update { c in if let i = c.devices.firstIndex(where: { $0.id == id }) { c.devices[i].profileID = profile } }
                    guard self.config.devices.first(where: { $0.id == id })?.profileID == profile else { self.desired.remove(id); self.refresh(); return }
                    self.applyNow(id); self.refresh()
                } catch { self.report("切换方案失败", error); self.refresh() }
            }
        } else if states[id] != .error {
            update { c in if let i = c.devices.firstIndex(where: { $0.id == id }) { c.devices[i].profileID = profile } }
        }
    }

    func toggle() {
        guard let id = config.target, !busy else { message = "请先选择目标键盘"; return }
        if states[id] == .apple || states[id] == .custom || states[id] == .error { restoreTarget() }
        else { applyTarget() }
    }
    func applyTarget() {
        guard canApply, let id = config.target else { message = "目标设备未连接、权限不足或恢复事务未就绪"; return }
        whenReleased { [weak self] in self?.applyNow(id); self?.refresh() }
    }
    private func applyNow(_ id: UUID) {
        guard !blocked, !starting, permission, let service = resolved[id],
              let d = config.devices.first(where: { $0.id == id }),
              let profile = config.profiles.first(where: { $0.id == d.profileID }) else { return }
        do {
            // Re-enumerate just before write: stale selection cannot modify a replacement service.
            let live = try backend.keyboards()
            guard live.contains(where: { $0.id == service && $0.identity == d.identity }) ||
                DeviceMatcher.unique(d.identity, among: live, saved: config.devices.map(\.identity))?.id == service else { throw HIDFailure.unavailable }
            if try recovery.record(service) != nil { throw MappingError.pendingRecovery }
            try recovery.apply(profile, to: service)
            let changed = try recovery.record(service) != nil
            if changed { desired.insert(id); owned.insert(service) }
            else { desired.remove(id) }
            var next = config
            if let i = next.devices.firstIndex(where: { $0.id == id }) { next.devices[i].lastActive = changed }
            do {
                try store.save(next); config = next
                message = changed ? "映射已验证 · \(profile.name)" : "原始映射已满足所选方案，无需修改"
            } catch { report("映射已验证，但启动偏好保存失败", error) }
            diagnostics.log("Mapping verified #\(service); changed=\(changed)")
        } catch { desired.remove(id); report("映射失败 #\(service)", error) }
    }

    func restoreTarget() {
        guard !busy, let id = config.target else { return }
        whenReleased { [weak self] in
            guard let self else { return }
            self.desired.remove(id)
            self.update { c in if let i = c.devices.firstIndex(where: { $0.id == id }) { c.devices[i].lastActive = false } }
            if let service = self.resolved[id] {
                do { try self.recovery.restore(service); self.owned.remove(service); self.message = "已恢复原始映射" }
                catch { self.report("恢复失败 #\(service)", error) }
            }
            self.refresh()
        }
    }
    func restoreAll() {
        guard !busy else { return }
        whenReleased { [weak self] in
            guard let self else { return }
            self.desired.removeAll()
            self.update { c in for i in c.devices.indices { c.devices[i].lastActive = false } }
            self.restoreAllNow(); self.refresh()
        }
    }
    private func restoreAllNow() {
        var failures = 0
        do {
            try recovery.migrate()
            for id in try recovery.ids() {
                do {
                    do { try recovery.restore(id) }
                    catch {
                        // A failed restore is not evidence that a service was removed.
                        // Require both an authoritative HID snapshot and independent registry absence.
                        guard let snapshot = try? backend.keyboards(),
                              !snapshot.contains(where: { $0.id == id }),
                              KSRegistryServiceAbsent(id) else { throw error }
                        try recovery.retireRemovedService(id, confirmedRemoved: true)
                    }
                    owned.remove(id)
                } catch { failures += 1; report("恢复失败 #\(id)", error) }
            }
        } catch { failures += 1; report("恢复事务读取失败", error) }
        unresolved = failures > 0
        message = failures == 0 ? "已恢复所有受管映射" : "\(failures) 项恢复失败；记录已保留"
    }

    private func whenReleased(_ work: @escaping () -> Void) {
        guard !busy else { return }
        busy = true
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        func attempt() {
            let flags = CGEventSource.flagsState(.combinedSessionState)
            if flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty {
                busy = false; work()
                if pendingRefresh { pendingRefresh = false; refresh() }
            } else if ProcessInfo.processInfo.systemUptime >= deadline {
                busy = false; starting = false; message = "请释放修饰键后重试"
                if pendingRefresh { pendingRefresh = false; refresh() }
            } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt() } }
        }
        DispatchQueue.main.async { attempt() }
    }

    private func syncHotkeys() {
        toggleRegistered = toggleKey.isRegistered
        restoreRegistered = restoreKey.isRegistered
    }
    private func bind(_ hotkey: Hotkey, _ shortcut: Shortcut?) -> Bool {
        let choice = shortcut.map { HotkeyChoice(label: $0.label, code: $0.code, modifiers: $0.modifiers) }
        return hotkey.bind(choice) == noErr
    }
    func setShortcut(_ shortcut: Shortcut?, restore: Bool) {
        guard canEdit else { return }
        defer { syncHotkeys() }
        var next = config
        if restore { next.restoreShortcut = shortcut } else { next.toggleShortcut = shortcut }
        let key = restore ? restoreKey : toggleKey
        let old = restore ? config.restoreShortcut : config.toggleShortcut
        do {
            _ = try next.validated()
            guard bind(key, shortcut) else { message = "快捷键冲突；原快捷键保留"; return }
            do { try store.save(next); config = next }
            catch { if !bind(key, old) { message = "快捷键回滚失败，请重新设置" }; throw error }
            message = "快捷键已保存"
        } catch { report("快捷键设置失败", error) }
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { report("登录启动设置失败", error) }
        loginStatus = SMAppService.mainApp.status
    }

    func saveProfile(_ profile: Profile) {
        guard canEdit, !config.devices.contains(where: { $0.profileID == profile.id && (desired.contains($0.id) || states[$0.id] == .error) }) else {
            message = "请先恢复使用该方案的设备"; return
        }
        update { c in
            if let i = c.profiles.firstIndex(where: { $0.id == profile.id }) { c.profiles[i] = profile }
            else { c.profiles.append(profile) }
        }
    }
    func deleteProfile(_ id: UUID) {
        guard id != Profile.appleID, !config.devices.contains(where: { $0.profileID == id }) else { message = "内置或正在使用的方案不能删除"; return }
        update { $0.profiles.removeAll { $0.id == id } }
    }

    func exportConfig() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "KeySwitch-config.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(config).write(to: url, options: .atomic); message = "配置已导出（包含设备识别信息）"
        } catch { report("导出失败", error) }
    }
    func importConfig() {
        guard canEdit else { return }
        defer { syncHotkeys() }
        do {
            guard try recovery.ids().isEmpty, desired.isEmpty else { message = "请先恢复所有设备"; return }
            let panel = NSOpenPanel(); panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
            guard panel.runModal() == .OK, let url = panel.url else { return }
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let size = attributes[.size] as? NSNumber, size.intValue <= 1_048_576 else { throw ConfigurationError.invalid }
            let next = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: url)).safeImport()
            let alert = NSAlert(); alert.messageText = "替换现有配置？"; alert.informativeText = "导入后不会自动应用映射。"
            alert.addButton(withTitle: "替换"); alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            let old = config
            _ = bind(toggleKey, nil); _ = bind(restoreKey, nil)
            do {
                guard bind(toggleKey, next.toggleShortcut), bind(restoreKey, next.restoreShortcut) else { throw ConfigurationError.invalid }
                var local = bindings; local.ids = [:]; try local.save(bindingsURL)
                try store.save(next)
                config = next; bindings = local; resolved = [:]; desired = []; refresh()
                message = "配置已导入；自动应用已关闭"
            } catch {
                _ = bind(toggleKey, nil); _ = bind(restoreKey, nil)
                let a = bind(toggleKey, old.toggleShortcut), b = bind(restoreKey, old.restoreShortcut)
                if !a || !b { diagnostics.log("Shortcut rollback failed", level: "ERROR") }
                throw error
            }
        } catch { report("导入失败", error) }
    }

    func requestPermission() { _ = KSRequestInputPermission(); refresh() }
    func privacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") { NSWorkspace.shared.open(url) }
    }
    func exportDiagnostics() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "KeySwitch-diagnostics.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let log = (try? String(contentsOf: diagnostics.file, encoding: .utf8)) ?? ""
            let summary = "KeySwitch 0.2.0\nmacOS \(ProcessInfo.processInfo.operatingSystemVersionString)\nInput monitoring: \(permission)\nOnline devices: \(keyboards.count)\nUnresolved: \(unresolved)\n\n"
            try (summary + log).write(to: url, atomically: true, encoding: .utf8)
            message = "诊断报告已导出"
        } catch { report("诊断导出失败", error) }
    }

    func quit() -> NSApplication.TerminateReply {
        guard !busy else { return .terminateCancel }
        let flags = CGEventSource.flagsState(.combinedSessionState)
        if !flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty { message = "请释放修饰键后退出"; return .terminateCancel }
        // Keep lastActive preference for explicit launch restoration, but restore physical mappings now.
        desired.removeAll(); restoreAllNow()
        if unresolved {
            let alert = NSAlert(); alert.messageText = "部分键盘未能恢复"
            alert.informativeText = "恢复记录已保留，可取消退出并重试。"
            alert.addButton(withTitle: "取消退出"); alert.addButton(withTitle: "保留记录并退出")
            return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
        }
        return .terminateNow
    }
    private func report(_ prefix: String, _ error: Error) {
        message = "\(prefix)：\(error.localizedDescription)"
        diagnostics.log("\(prefix) [\((error as NSError).domain):\((error as NSError).code)]", level: "ERROR")
    }
}
