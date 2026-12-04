import AppKit
import Carbon
import CoreGraphics
import HIDBridge
import KeySwitchCore
import OSLog

final class StatusController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let backend = HIDBackend()
    private lazy var coordinator = MappingCoordinator(
        backend: backend,
        store: FileRecoveryStore(url: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/KeySwitch/recovery.json")),
        bootID: { KSBootID() }
    )
    private let prefs = UserDefaults.standard
    private let logger = Logger(subsystem: "io.github.sky0458.KeySwitch", category: "mapping")
    private let hotkey = Hotkey()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var selected: UInt64?
    private var active = false
    private var busy = false
    private var fault = false
    private var message = "默认映射 · 未修改系统"
    private var hotkeyIndex: Int = 0
    private var shortcutMessage = ""
    private var left: Bool { prefs.object(forKey: "left") as? Bool ?? true }
    private var right: Bool { prefs.object(forKey: "right") as? Bool ?? true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "KeySwitch")
            button.imagePosition = .imageLeft
        }
        hotkey.action = { [weak self] in self?.toggle() }
        let saved = prefs.object(forKey: "hotkeyIndex") as? Int ?? 0
        hotkeyIndex = HotkeyChoice.choices.indices.contains(saved) ? saved : -1
        if hotkeyIndex >= 0 {
            let result = hotkey.bind(HotkeyChoice.choices[hotkeyIndex])
            if result != noErr { shortcutMessage = "快捷键注册失败 (\(result))，请重新选择。" }
        }
        // A crash must not silently re-enable the Apple profile on launch.
        if hasPending() {
            whenReleased { [weak self] in self?.performRestore(); self?.rebuild() }
        }
        rebuild()
    }

    func menuWillOpen(_ menu: NSMenu) {
        if active && !busy {
            do {
                guard let record = try coordinator.pending() else { throw MappingError.pendingRecovery }
                guard try AppleProfile.equivalent(backend.read(device: record.device), record.applied) else {
                    throw MappingError.changedExternally
                }
                fault = false
                message = "Apple 映射 · 已验证"
            } catch { report(error) }
        }
        rebuild()
    }

    private func hasPending() -> Bool {
        do { return try coordinator.pending() != nil }
        catch {
            fault = true
            message = "恢复记录无法读取：\(error.localizedDescription)"
            return true
        }
    }

    private func item(_ title: String, action: Selector? = nil, enabled: Bool = true,
                      state: NSControl.StateValue = .off, object: Any? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled && action != nil
        item.state = state
        item.representedObject = object
        return item
    }

    private func updateIcon() {
        statusItem.button?.title = busy ? " …" : fault ? " !" : active ? " MAC" : " DEF"
        statusItem.button?.toolTip = message
    }

    private func rebuild() {
        let pending = hasPending()
        var devices: [Keyboard] = []
        var deviceError: String?
        do {
            devices = try backend.keyboards()
            if !pending, let id = selected, !devices.contains(where: { $0.id == id }) { selected = nil }
        } catch {
            deviceError = error.localizedDescription
            if !pending { selected = nil }
        }
        menu.removeAllItems()
        menu.addItem(item("KeySwitch 0.1.0"))
        menu.addItem(item(message))
        menu.addItem(.separator())
        menu.addItem(item("默认映射 / 恢复原始", action: #selector(restoreAction), enabled: !busy && pending,
                          state: !pending && !fault ? .on : .off))
        menu.addItem(item("Apple 映射", action: #selector(applyAction),
                          enabled: !busy && !pending && selected != nil, state: active && !fault ? .on : .off))
        menu.addItem(item("切换映射", action: #selector(toggleAction), enabled: !busy && (pending || selected != nil)))
        menu.addItem(.separator())

        let deviceMenu = NSMenu()
        deviceMenu.autoenablesItems = false
        if let deviceError {
            deviceMenu.addItem(item(deviceError))
        } else {
            for device in devices {
                deviceMenu.addItem(item(device.label, action: #selector(selectDevice(_:)),
                                        enabled: !busy && !pending, state: selected == device.id ? .on : .off,
                                        object: NSNumber(value: device.id)))
            }
            if devices.isEmpty { deviceMenu.addItem(item("没有可用键盘")) }
        }
        deviceMenu.addItem(.separator())
        deviceMenu.addItem(item("刷新设备", action: #selector(refreshAction), enabled: !busy))
        let deviceRoot = NSMenuItem(title: "目标键盘", action: nil, keyEquivalent: "")
        deviceRoot.isEnabled = true
        deviceRoot.submenu = deviceMenu
        menu.addItem(deviceRoot)

        let sideMenu = NSMenu()
        sideMenu.autoenablesItems = false
        sideMenu.addItem(item("左侧 Win ↔ Alt", action: #selector(toggleLeft), enabled: !pending && !busy, state: left ? .on : .off))
        sideMenu.addItem(item("右侧 Win ↔ Alt", action: #selector(toggleRight), enabled: !pending && !busy, state: right ? .on : .off))
        let sideRoot = NSMenuItem(title: "Apple 映射设置", action: nil, keyEquivalent: "")
        sideRoot.isEnabled = true
        sideRoot.submenu = sideMenu
        menu.addItem(sideRoot)

        let shortcutMenu = NSMenu()
        shortcutMenu.autoenablesItems = false
        for (index, choice) in HotkeyChoice.choices.enumerated() {
            shortcutMenu.addItem(item(choice.label, action: #selector(selectHotkey(_:)), enabled: !busy,
                                      state: hotkeyIndex == index && hotkey.isRegistered ? .on : .off, object: index))
        }
        shortcutMenu.addItem(item("禁用", action: #selector(selectHotkey(_:)), enabled: !busy,
                                  state: hotkeyIndex == -1 ? .on : .off, object: -1))
        if !shortcutMessage.isEmpty { shortcutMenu.addItem(item(shortcutMessage)) }
        let shortcutRoot = NSMenuItem(title: "全局切换快捷键", action: nil, keyEquivalent: "")
        shortcutRoot.isEnabled = true
        shortcutRoot.submenu = shortcutMenu
        menu.addItem(shortcutRoot)
        menu.addItem(.separator())
        menu.addItem(item(KSHasInputPermission() ? "输入监控：已授权" : "授权输入监控…",
                          action: #selector(permissionAction), enabled: !busy && !KSHasInputPermission()))
        menu.addItem(item("打开输入监控设置", action: #selector(openPrivacy)))
        menu.addItem(item("退出 KeySwitch（恢复映射）", action: #selector(quitAction), enabled: !busy))
        updateIcon()
    }

    @objc private func refreshAction() { rebuild() }
    @objc private func selectDevice(_ sender: NSMenuItem) {
        guard !busy, !hasPending(), let number = sender.representedObject as? NSNumber else { return }
        selected = number.uint64Value
        message = "默认映射 · 已选择键盘"
        rebuild()
    }
    @objc private func toggleLeft() {
        guard !busy, !hasPending(), !left || right else { return }
        prefs.set(!left, forKey: "left")
        rebuild()
    }
    @objc private func toggleRight() {
        guard !busy, !hasPending(), !right || left else { return }
        prefs.set(!right, forKey: "right")
        rebuild()
    }
    @objc private func selectHotkey(_ sender: NSMenuItem) {
        guard !busy, let index = sender.representedObject as? Int else { return }
        if index == hotkeyIndex && hotkey.isRegistered { return }
        let choice = HotkeyChoice.choices.indices.contains(index) ? HotkeyChoice.choices[index] : nil
        let result = hotkey.bind(choice)
        if result == noErr {
            hotkeyIndex = index
            prefs.set(index, forKey: "hotkeyIndex")
            shortcutMessage = ""
        } else { shortcutMessage = "注册失败 (\(result))；原快捷键保持不变。" }
        rebuild()
    }

    @objc private func permissionAction() {
        _ = KSRequestInputPermission()
        rebuild()
    }
    @objc private func openPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func toggleAction() { toggle() }
    private func toggle() {
        if hasPending() { restoreAction() } else { applyAction() }
    }

    /// No key event tap: only check aggregate modifier state during a requested switch.
    private func whenReleased(_ work: @escaping () -> Void) {
        guard !busy else { return }
        busy = true
        updateIcon()
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        func attempt() {
            let flags = CGEventSource.flagsState(.combinedSessionState)
            if flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty {
                busy = false
                work()
            } else if ProcessInfo.processInfo.systemUptime >= deadline {
                busy = false
                message = "请释放修饰键后重试"
                rebuild()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt() }
            }
        }
        DispatchQueue.main.async { attempt() }
    }

    @objc private func applyAction() {
        guard !hasPending(), let id = selected else {
            message = "请先选择目标键盘，或恢复上一次映射"
            rebuild()
            return
        }
        whenReleased { [weak self] in
            guard let self else { return }
            do {
                try self.coordinator.apply(device: id, left: self.left, right: self.right)
                self.active = true
                self.fault = false
                self.message = "Apple 映射 · 已验证"
                self.logger.info("Apple profile applied")
            } catch { self.report(error) }
            self.rebuild()
        }
    }

    @objc private func restoreAction() {
        whenReleased { [weak self] in self?.performRestore(); self?.rebuild() }
    }

    private func performRestore() {
        do {
            try coordinator.restore()
            active = false
            fault = false
            message = "默认映射 · 已恢复"
            logger.info("Original mapping restored")
        } catch { report(error) }
    }

    private func report(_ error: Error) {
        fault = true
        message = error.localizedDescription
        logger.error("Mapping operation failed: \(error.localizedDescription, privacy: .private)")
    }

    @objc private func quitAction() { NSApp.terminate(nil) }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if busy { return .terminateCancel }
        if hasPending() {
            let flags = CGEventSource.flagsState(.combinedSessionState)
            if !flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty {
                message = "请释放修饰键后再退出"
                rebuild()
                return .terminateCancel
            }
            performRestore()
            if hasPending() {
                rebuild()
                let alert = NSAlert()
                alert.messageText = "未能安全恢复原始键位"
                alert.informativeText = message + "\n恢复记录会保留。建议留在程序内重试，或重启 Mac。"
                alert.addButton(withTitle: "取消退出")
                alert.addButton(withTitle: "保留恢复记录并退出")
                return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
            }
        }
        return .terminateNow
    }
}
