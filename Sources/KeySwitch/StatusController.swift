import AppKit
import Combine
import SwiftUI
import KeySwitchCore

final class StatusController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = AppCoordinator()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var subscription: AnyCancellable?
    private var window: NSWindow?
    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.delegate = self; menu.autoenablesItems = false
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "KeySwitch")
            button.imagePosition = .imageLeft
            button.target = self; button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        subscription = model.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.updateIcon() } }
        model.start(); updateIcon()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { model.quit() }
    private func updateIcon() {
        item.button?.title = " " + model.statusText; item.button?.toolTip = model.tooltip
    }
    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            rebuild(); item.menu = menu; item.button?.performClick(nil)
        } else { model.toggle() }
    }
    func menuDidClose(_ menu: NSMenu) { item.menu = nil }
    func menuWillOpen(_ menu: NSMenu) { model.refresh(); rebuild() }
    private func entry(_ title: String, _ action: Selector? = nil, enabled: Bool = true, object: Any? = nil,
                       checked: Bool = false) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self; entry.isEnabled = enabled && action != nil
        entry.representedObject = object; entry.state = checked ? .on : .off
        return entry
    }
    private func rebuild() {
        menu.removeAllItems()
        menu.addItem(entry("KeySwitch 0.2.0")); menu.addItem(entry(model.message))
        menu.addItem(entry(model.target?.identity.name ?? "尚未选择键盘"))
        menu.addItem(.separator())
        menu.addItem(entry("默认映射 / 恢复原始", #selector(restore), enabled: !model.busy && model.target != nil, checked: model.targetState == .original))
        menu.addItem(entry("应用已选方案", #selector(apply), enabled: model.canApply && model.targetState == .original,
                           checked: [.apple, .custom].contains(model.targetState)))
        let profiles = NSMenu(); profiles.autoenablesItems = false
        for p in model.config.profiles {
            profiles.addItem(entry(p.name, #selector(profile(_:)), enabled: model.canEdit && model.target != nil, object: p.id.uuidString, checked: model.target?.profileID == p.id))
        }
        let root = NSMenuItem(title: "映射方案", action: nil, keyEquivalent: ""); root.submenu = profiles; menu.addItem(root)
        let devices = NSMenu(); devices.autoenablesItems = false
        for d in model.config.devices {
            devices.addItem(entry("\(d.identity.name) · \(model.states[d.id]?.rawValue ?? "OFF")", #selector(target(_:)), enabled: model.canEdit, object: d.id.uuidString, checked: model.config.target == d.id))
        }
        devices.addItem(.separator())
        for k in model.keyboards { devices.addItem(entry("选择：\(k.label)", #selector(bind(_:)), enabled: model.canEdit, object: NSNumber(value: k.id))) }
        let dev = NSMenuItem(title: "目标键盘", action: nil, keyEquivalent: ""); dev.submenu = devices; menu.addItem(dev)
        menu.addItem(entry("全部恢复默认  \(model.config.restoreShortcut?.label ?? "")", #selector(restoreAll), enabled: !model.busy))
        menu.addItem(.separator())
        menu.addItem(entry("设置 / 设备管理…", #selector(settings)))
        menu.addItem(entry("导出诊断信息…", #selector(diagnostic)))
        if !model.permission { menu.addItem(entry("授权输入监控…", #selector(permission))) }
        menu.addItem(.separator()); menu.addItem(entry("退出 KeySwitch", #selector(quit), enabled: !model.busy))
    }
    @objc private func restore() { model.restoreTarget() }
    @objc private func apply() { model.applyTarget() }
    @objc private func restoreAll() { model.restoreAll() }
    @objc private func profile(_ sender: NSMenuItem) {
        guard let id = model.config.target, let value = sender.representedObject as? String, let profile = UUID(uuidString: value) else { return }
        model.setProfile(profile, for: id)
    }
    @objc private func target(_ sender: NSMenuItem) {
        if let value = sender.representedObject as? String, let id = UUID(uuidString: value) { model.select(id) }
    }
    @objc private func bind(_ sender: NSMenuItem) {
        if let id = (sender.representedObject as? NSNumber)?.uint64Value,
           let k = model.keyboards.first(where: { $0.id == id }) { model.bindDevice(k) }
    }
    @objc private func permission() { model.requestPermission() }
    @objc private func diagnostic() { model.exportDiagnostics() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func settings() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 490),
                styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "KeySwitch 设置"; w.isReleasedWhenClosed = false
            w.contentViewController = NSHostingController(rootView: SettingsView(model: model))
            w.center(); window = w
        }
        NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
    }
}
