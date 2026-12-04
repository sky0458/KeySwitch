import AppKit
import Combine
import CoreGraphics
import ApplicationServices
import KeySwitchCore
import ServiceManagement
import OSLog

final class SessionController: ObservableObject {
    private let engine = EventTapEngine()
    private let shortcuts = GlobalShortcuts()
    private let prefs = UserDefaults.standard
    private let logger = Logger(subsystem: "io.github.sky0458.KeySwitch", category: "session")
    private var timer: Timer?
    private var wakeTokens: [NSObjectProtocol] = []
    private var generation = 0
    @Published private(set) var mapping = ModifierMapping.apple
    @Published private(set) var position = TapPosition.sessionTail
    @Published private(set) var replay = true
    @Published private(set) var statistics = TapStatistics()
    @Published private(set) var enabled = false
    @Published private(set) var inspecting = false
    @Published private(set) var busy = false
    @Published private(set) var message = "默认模式：不修改输入"
    @Published private(set) var authorized = false
    @Published private(set) var inputMonitoring = false
    private var permissionWatch: Timer?
    private var permissionWatchDeadline: TimeInterval = 0
    @Published private(set) var sample: ModifierSample?
    @Published private(set) var shortcut: Shortcut? = .defaultToggle
    @Published private(set) var shortcutRegistered = false
    @Published private(set) var stopRegistered = false
    @Published private(set) var loginStatus = SMAppService.mainApp.status

    var title: String { busy ? "…" : enabled ? (statistics.converted > 0 ? "MAC" : "MAC?") : "DEF" }
    var tip: String { "\(enabled ? mapping.title : "默认模式") · \(shortcutRegistered ? shortcut?.label ?? "" : "无切换快捷键")\n\(message)" }

    func start() {
        // New preference keys; never consume previous HID configuration.
        if let raw = prefs.string(forKey: "remote.tap.position.v3"), let value = TapPosition(rawValue: raw) { position = value }
        replay = prefs.object(forKey: "remote.replay.v3") as? Bool ?? true
        if let data = prefs.data(forKey: "remote.mapping.v1"),
           let value = try? JSONDecoder().decode(ModifierMapping.self, from: data), value != .identity { mapping = value }
        if prefs.bool(forKey: "remote.shortcut.disabled") { shortcut = nil }
        else if let data = prefs.data(forKey: "remote.shortcut.v1"),
                let value = try? JSONDecoder().decode(Shortcut.self, from: data), value.valid, value.compatible(with: mapping) { shortcut = value }
        shortcuts.onToggle = { [weak self] in self?.toggle() }
        shortcuts.onStop = { [weak self] in self?.forceDefault("已通过恢复快捷键关闭转换；请释放所有修饰键") }
        stopRegistered = shortcuts.registerStop()
        shortcutRegistered = shortcuts.bind(shortcut) && shortcut != nil
        if !stopRegistered || (shortcut != nil && !shortcutRegistered) { message = "快捷键注册冲突；可使用右键菜单操作" }
        engine.fault = { [weak self] reason in self?.handleFailure(reason) }
        refreshPermissions()
        let center = NSWorkspace.shared.notificationCenter
        wakeTokens.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.forceDefault("睡眠前已关闭转换") })
        wakeTokens.append(center.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.forceDefault("会话切换，已关闭转换") })
        wakeTokens.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.refreshPermissions() })
        if hasLegacyRecovery() {
            message = "检测到旧版 HID 恢复记录；请先用旧版恢复，或重启 Mac 后确认原始键位。"
        }
    }

    private func hasLegacyRecovery() -> Bool {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/KeySwitch")
        if FileManager.default.fileExists(atPath: root.appendingPathComponent("recovery.json").path) { return true }
        return ((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("transactions").path)) ?? []).contains { $0.hasSuffix(".json") }
    }
    func refreshPermissions() {
        authorized = EventTapEngine.authorized
        inputMonitoring = EventTapEngine.inputMonitoring
        loginStatus = SMAppService.mainApp.status
        if (enabled || inspecting) && (!authorized || !engine.running) { forceDefault("权限失效或事件监听停止；已回退默认模式") }
    }
    func requestPermissions() {
        refreshPermissions()
        if !authorized { requestAccessibility() }
        else if !inputMonitoring { requestInputMonitoring() }
        else { message = "权限检查通过，请重新启用转换" }
    }
    func requestAccessibility() {
        refreshPermissions()
        guard !authorized else { message = "辅助功能已授权"; return }
        EventTapEngine.requestAccessibility()
        // TCC prompts are asynchronous and may not repeat. Always provide a
        // direct route to the exact pane, independent of the system dialog.
        openPrivacy(true)
        message = "请在辅助功能中添加并打开 KeySwitch，授权后返回此窗口。"
    }
    func requestInputMonitoring() {
        refreshPermissions()
        guard !inputMonitoring else { message = "输入监控已授权"; return }
        EventTapEngine.requestInputMonitoring()
        openPrivacy(false)
        message = "请在输入监控中添加并打开 KeySwitch；若系统要求，退出并重新启动。"
    }
    func openPrivacy(_ accessibility: Bool) {
        let suffix = accessibility ? "Privacy_Accessibility" : "Privacy_ListenEvent"
        let fallback = "x-apple.systempreferences:com.apple.preference.security?" + suffix
        let preferred = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?" + suffix
        var opened = false
        for address in [preferred, fallback] {
            if let url = URL(string: address), NSWorkspace.shared.open(url) { opened = true; break }
        }
        if !opened { message = "请手动打开系统设置 → 隐私与安全性 → " + (accessibility ? "辅助功能" : "输入监控") }
        watchPermissions()
    }
    private func watchPermissions() {
        permissionWatchDeadline = ProcessInfo.processInfo.systemUptime + 120
        guard permissionWatch == nil else { return }
        let watch = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            let previous = self.authorized
            self.refreshPermissions()
            if !previous && self.authorized {
                self.message = "辅助功能已授权，请再次启用转换；若失败可补充输入监控或重启应用。"
            }
            if (self.authorized && self.inputMonitoring) || ProcessInfo.processInfo.systemUptime >= self.permissionWatchDeadline {
                self.permissionWatch?.invalidate(); self.permissionWatch = nil
            }
        }
        permissionWatch = watch
        RunLoop.main.add(watch, forMode: .common)
    }
    func toggle() { if enabled { stop() } else { activate() } }
    func activate() {
        guard !busy, !enabled else { return }
        refreshPermissions()
        guard authorized else { requestAccessibility(); return }
        guard mapping != .identity else { message = "请选择非默认映射"; return }
        guard engine.startIfNeeded(position: position) else {
            if !inputMonitoring { requestInputMonitoring() }
            else { message = "已授权但无法创建会话事件 Tap；请退出并重启 KeySwitch，再试一次。" }
            return
        }
        // Observe raw input while waiting for the initiating chord to be released.
        transition { [weak self] in
            guard let self else { return }
            if self.engine.setActive(true, mapping: self.mapping, position: self.position, replay: self.replay) {
                self.enabled = true; self.statistics = TapStatistics(); self.message = "已启用，等待捕获远程修饰键；MAC? 表示尚未观察到转换"
                self.startTimer()
                self.logger.info("Session mapping enabled")
            } else { self.forceDefault("无法启用事件转换") }
        }
    }

    func stop() {
        guard !busy else { forceDefault("已紧急关闭转换；请释放全部修饰键"); return }
        guard enabled else { return }
        transition { [weak self] in
            guard let self else { return }
            _ = self.engine.setActive(false, mapping: self.mapping, position: self.position)
            self.enabled = false; self.message = "默认模式：不修改输入"; self.updateTimer()
            self.logger.info("Session mapping disabled")
        }
    }

    func forceDefault(_ reason: String) {
        generation += 1; busy = false
        _ = engine.setActive(false, mapping: mapping, position: position)
        _ = engine.setInspecting(false, position: position)
        enabled = false; inspecting = false; sample = nil; statistics = TapStatistics()
        message = reason; updateTimer()
    }
    private func handleFailure(_ reason: String) { forceDefault(reason); logger.error("Event tap failed open") }

    private func transition(_ operation: @escaping () -> Void) {
        busy = true; generation += 1
        let ticket = generation
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        func attempt() {
            guard ticket == generation else { return }
            guard engine.running, EventTapEngine.authorized else { forceDefault("事件 Tap 不可用"); return }
            if engine.canChange() { busy = false; operation() }
            else if ProcessInfo.processInfo.systemUptime >= deadline {
                busy = false
                message = "按键尚未释放，未切换；必要时使用紧急关闭"
                if !enabled && !inspecting { _ = engine.setActive(false, mapping: mapping, position: position) }
            } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt() } }
        }
        DispatchQueue.main.async { attempt() }
    }

    func setReplay(_ value: Bool) {
        guard !enabled, !busy, !inspecting else { return }
        replay = value; prefs.set(value, forKey: "remote.replay.v3")
    }
    func setPosition(_ value: TapPosition) {
        guard !enabled, !busy, !inspecting else { message = "请先关闭转换和检测，再切换事件位置"; return }
        position = value; statistics = TapStatistics()
        prefs.set(value.rawValue, forKey: "remote.tap.position.v3")
        message = "事件位置已切换，重新启用后测试远程 Alt"
    }
    func setMapping(_ value: ModifierMapping) {
        guard !enabled, !busy, value != .identity else { message = "请先关闭转换，再修改映射"; return }
        guard shortcut?.compatible(with: value) != false else { message = "当前快捷键包含将被映射的 Control，请先换成 Shift + F 键"; return }
        mapping = value
        if let data = try? JSONEncoder().encode(value) { prefs.set(data, forKey: "remote.mapping.v1") }
        message = "映射方案已保存"
    }
    func setShortcut(_ value: Shortcut?) {
        guard !busy, value?.compatible(with: mapping) != false else { message = "快捷键与当前映射冲突"; return }
        guard shortcuts.bind(value) else { message = "快捷键注册失败，保留原快捷键"; return }
        shortcut = value; shortcutRegistered = value != nil
        prefs.set(value == nil, forKey: "remote.shortcut.disabled")
        if let value, let data = try? JSONEncoder().encode(value) { prefs.set(data, forKey: "remote.shortcut.v1") }
        message = value.map { "切换快捷键已保存：" + $0.label } ?? "切换快捷键已禁用"
    }
    func setInspector(_ value: Bool) {
        if busy {
            if !value && inspecting { forceDefault("检测关闭，已取消待处理切换") }
            return
        }
        if value {
            refreshPermissions()
            guard authorized else { requestAccessibility(); return }
        }
        if engine.setInspecting(value, position: position) { inspecting = value; sample = nil; statistics = engine.statistics; updateTimer() }
        else if !inputMonitoring { requestInputMonitoring() }
        else { message = "无法启动检测；请退出并重启 KeySwitch，再试一次。" }
    }
    func setLogin(_ value: Bool) {
        do { if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { message = "登录启动设置失败：" + error.localizedDescription }
        loginStatus = SMAppService.mainApp.status
    }

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    private func updateTimer() {
        if enabled || inspecting { startTimer() } else { timer?.invalidate(); timer = nil }
    }
    private func tick() {
        if !engine.running { forceDefault("事件 Tap 已失效；回退默认模式"); return }
        let latest = engine.statistics
        if statistics != latest { statistics = latest }
        if inspecting && engine.hasSampleChange { sample = engine.takeSample() }
        if !EventTapEngine.authorized { forceDefault("系统权限已撤销") }
    }
    func quit() {
        forceDefault("退出，已关闭事件转换")
        permissionWatch?.invalidate(); permissionWatch = nil
        wakeTokens.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        wakeTokens.removeAll()
    }
}
