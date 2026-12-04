import AppKit
import SwiftUI
import Combine

final class StatusController: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let model = SessionController()
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var subscription: AnyCancellable?
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.autoenablesItems = false; menu.delegate = self
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "KeySwitch")
            button.imagePosition = .imageLeft
            button.target = self; button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        subscription = model.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.refreshIcon() } }
        model.start(); refreshIcon()
    }
    private func refreshIcon() { item.button?.title = " " + model.title; item.button?.toolTip = model.tip }
    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            rebuild(); item.menu = menu; item.button?.performClick(nil)
        } else { model.toggle() }
    }
    func menuWillOpen(_ menu: NSMenu) { model.refreshPermissions(); rebuild() }
    func menuDidClose(_ menu: NSMenu) { item.menu = nil }
    private func add(_ title: String, _ action: Selector? = nil, enabled: Bool = true, checked: Bool = false) {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self; entry.isEnabled = action != nil && enabled; entry.state = checked ? .on : .off
        menu.addItem(entry)
    }
    private func rebuild() {
        menu.removeAllItems()
        add("KeySwitch 0.2.2 · 远程键盘"); add(model.message)
        if model.enabled { add("键盘事件 \(model.statistics.keyboard) · 已转换 \(model.statistics.converted)") }
        menu.addItem(.separator())
        add("默认模式", #selector(stop), enabled: model.enabled && !model.busy, checked: !model.enabled)
        add("Apple / 自定义模式", #selector(enable), enabled: !model.enabled && !model.busy, checked: model.enabled)
        add("切换  \(model.shortcutRegistered ? model.shortcut?.label ?? "" : "")", #selector(toggle), enabled: !model.busy)
        add("紧急关闭转换", #selector(emergency))
        menu.addItem(.separator())
        add("设置 / 按键检测…", #selector(settings))
        if !model.authorized { add("授权辅助功能…", #selector(permission)) }
        if !model.inputMonitoring { add("授权输入监控…", #selector(inputPermission)) }
        menu.addItem(.separator()); add("退出 KeySwitch", #selector(quit))
    }
    @objc private func stop() { model.stop() }
    @objc private func enable() { model.activate() }
    @objc private func toggle() { model.toggle() }
    @objc private func emergency() { model.forceDefault("已紧急关闭转换；请释放全部修饰键") }
    @objc private func permission() { model.requestAccessibility() }
    @objc private func inputPermission() { model.requestInputMonitoring() }
    func applicationDidBecomeActive(_ notification: Notification) { model.refreshPermissions() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func settings() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 570, height: 480),
                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.title = "KeySwitch 设置"; w.isReleasedWhenClosed = false; w.delegate = self
            w.contentViewController = NSHostingController(rootView: SettingsView(model: model))
            w.center(); window = w
        }
        model.refreshPermissions(); NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) { model.setInspector(false) }
    func applicationWillTerminate(_ notification: Notification) { model.quit() }
}
