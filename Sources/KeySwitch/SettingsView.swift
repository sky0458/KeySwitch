import SwiftUI
import AppKit
import ServiceManagement
import KeySwitchCore

struct SettingsView: View {
    @ObservedObject var model: AppCoordinator
    @State private var tab = "通用"
    @State private var editing: Profile?
    @State private var recording: Recording?
    struct Recording: Identifiable { let id = UUID(); let restore: Bool }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TabView(selection: $tab) {
                general.tabItem { Label("通用", systemImage: "gear") }.tag("通用")
                devices.tabItem { Label("设备", systemImage: "keyboard") }.tag("设备")
                profiles.tabItem { Label("映射", systemImage: "arrow.left.arrow.right") }.tag("映射")
                shortcuts.tabItem { Label("快捷键", systemImage: "command") }.tag("快捷键")
                diagnostics.tabItem { Label("诊断", systemImage: "waveform.path") }.tag("诊断")
            }
            Divider()
            Text(model.message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
        .padding(16).frame(minWidth: 680, minHeight: 450)
        .sheet(item: $editing) { profile in
            ProfileEditor(profile: profile) { updated in model.saveProfile(updated); editing = nil } cancel: { editing = nil }
        }
        .sheet(item: $recording) { request in
            ShortcutRecorder { shortcut in model.setShortcut(shortcut, restore: request.restore); recording = nil } cancel: { recording = nil }
        }
    }

    private var general: some View {
        Form {
            Section("启动与运行") {
                Toggle("登录 macOS 时启动", isOn: Binding(get: { model.loginStatus == .enabled }, set: model.setLogin))
                if model.loginStatus == .requiresApproval {
                    Text("请在系统设置 → 通用 → 登录项与扩展中允许 KeySwitch").foregroundStyle(.orange)
                }
                Toggle("正常启动时恢复上次使用的映射", isOn: Binding(get: { model.config.restoreOnLaunch }, set: { v in model.update { $0.restoreOnLaunch = v } }))
                Text("默认保持原始映射。发现异常退出事务时，仅执行恢复。内置键盘不会自动启用映射。").font(.caption).foregroundStyle(.secondary)
                Text("退出时恢复所有原始映射 · 睡眠唤醒时重新校验").font(.caption)
            }
            Section("配置文件") {
                HStack {
                    Button("导入 JSON…", action: model.importConfig)
                    Button("导出 JSON…", action: model.exportConfig)
                }
                Text("导出包含设备识别信息，但不包含本机 Registry ID 或恢复事务；导入后自动应用关闭。").font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped).disabled(!model.canEdit)
    }

    private var devices: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack { Text("已保存的键盘").font(.headline); Spacer(); Button("刷新", action: { model.refresh() }) }
                if model.config.devices.isEmpty { Text("请先选择下方实际连接的键盘。").foregroundStyle(.secondary) }
                ForEach(model.config.devices) { device in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: "keyboard")
                            Text(device.identity.name).fontWeight(.medium)
                            Text(device.identity.transport).foregroundStyle(.secondary)
                            Spacer()
                            Text(model.states[device.id]?.rawValue ?? "OFF").monospaced()
                            Button(model.config.target == device.id ? "当前目标" : "设为目标") { model.select(device.id) }.disabled(model.config.target == device.id || !model.canEdit)
                        }
                        Picker("映射方案", selection: Binding(get: { device.profileID }, set: { model.setProfile($0, for: device.id) })) {
                            ForEach(model.config.profiles) { p in Text(p.name).tag(p.id) }
                        }.disabled(!model.canEdit)
                        Toggle("高可信设备重连时自动应用", isOn: Binding(get: { device.autoReconnect }, set: { value in
                            model.update { c in if let i = c.devices.firstIndex(where: { $0.id == device.id }) { c.devices[i].autoReconnect = value } }
                        })).disabled(!model.canEdit || device.identity.builtIn)
                        if model.states[device.id] == .offline {
                            Menu("手动重新绑定…") {
                                ForEach(model.keyboards) { k in Button(k.label) { model.bindDevice(k, to: device.id) } }
                            }.disabled(!model.canEdit)
                        }
                    }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }
                Divider()
                Text("实际连接的 HID 服务").font(.headline)
                ForEach(model.keyboards) { keyboard in
                    HStack {
                        Text(keyboard.label)
                        if keyboard.builtIn { Text("内置").font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Button("选择 / 添加") { model.bindDevice(keyboard) }.disabled(!model.canEdit)
                    }
                }
                Text("USB 接收器和无法确认身份的设备重连后需手动绑定，不会猜测物理键盘。").font(.caption).foregroundStyle(.secondary)
            }.padding()
        }
    }

    private var profiles: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("映射方案").font(.headline); Spacer()
                    Button("新建") { editing = Profile(name: "新方案", rules: Profile.apple().rules) }
                }
                ForEach(model.config.profiles) { p in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(p.name).fontWeight(.medium)
                            Text("\(p.rules.count) 条规则\(p.id == Profile.appleID ? " · 内置" : "")").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("编辑") { editing = p }
                        Button("复制") { editing = Profile(name: p.name + " 副本", rules: p.rules) }
                        Button("删除") { model.deleteProfile(p.id) }.disabled(p.id == Profile.appleID)
                    }
                    Divider()
                }
                Text("单键映射作用于物理 HID Usage；保留左右修饰键。修改 Ctrl/Shift 可能影响快捷键，必要时使用菜单恢复。").font(.caption).foregroundStyle(.secondary)
            }.padding().disabled(!model.canEdit)
        }
    }

    private var shortcuts: some View {
        Form {
            Section("全局快捷键") {
                shortcutRow("切换当前键盘", value: model.config.toggleShortcut, restore: false)
                shortcutRow("恢复所有受管键盘", value: model.config.restoreShortcut, restore: true)
                Text("录制 Control 或 Control + Shift 与普通键的组合。使用物理键码，避免依赖会被交换的 Win/Alt。").font(.caption).foregroundStyle(.secondary)
                Text("若自定义映射改变 Control/Shift，菜单恢复仍可用。").font(.caption)
            }
        }.formStyle(.grouped).disabled(!model.canEdit)
    }
    private func shortcutRow(_ name: String, value: Shortcut?, restore: Bool) -> some View {
        HStack {
            Text(name); Spacer(); Text(value.map { (restore ? model.restoreRegistered : model.toggleRegistered) ? $0.label : $0.label + "（未注册）" } ?? "已禁用").monospaced()
            Button("录制…") { recording = Recording(restore: restore) }
            Button("禁用") { model.setShortcut(nil, restore: restore) }
        }
    }

    private var diagnostics: some View {
        Form {
            Section("运行状态") {
                LabeledContent("版本", value: "0.2.0")
                LabeledContent("输入监控", value: model.permission ? "已授权" : "未授权")
                LabeledContent("恢复事务", value: model.unresolved ? "需要处理" : "正常")
                LabeledContent("连接设备数", value: "\(model.keyboards.count)")
                LabeledContent("设备监听", value: model.observing ? "运行中" : "未启动（可手动刷新）")
                HStack { Button("请求授权", action: model.requestPermission); Button("打开系统设置", action: model.privacySettings) }
                Button("恢复全部映射", action: model.restoreAll).disabled(model.busy)
            }
            Section("日志") {
                Toggle("启用 DEBUG 日志", isOn: Binding(get: { model.config.debugLogging }, set: { v in model.update { $0.debugLogging = v } }))
                Button("导出诊断报告…", action: model.exportDiagnostics)
                Text("不记录实际输入内容及设备序列号。").font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }
}

private struct ProfileEditor: View {
    @State var profile: Profile
    let save: (Profile) -> Void
    let cancel: () -> Void
    private let keys: [(UInt64, String)] = [
        (0x7000000E0, "左 Control"), (0x7000000E1, "左 Shift"),
        (0x7000000E2, "左 Alt / Option"), (0x7000000E3, "左 Win / Command"),
        (0x7000000E4, "右 Control"), (0x7000000E5, "右 Shift"),
        (0x7000000E6, "右 Alt / Option"), (0x7000000E7, "右 Win / Command"),
        (0x700000039, "Caps Lock"), (0x700000029, "Escape")
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("编辑映射方案").font(.headline)
            TextField("方案名称", text: $profile.name).disabled(profile.id == Profile.appleID)
            ScrollView {
                VStack {
                    ForEach(keys, id: \.0) { key in
                        Picker(key.1, selection: Binding(get: {
                            profile.rules.first(where: { $0.source == key.0 })?.destination ?? 0
                        }, set: { value in
                            profile.rules.removeAll { $0.source == key.0 }
                            if value != 0 { profile.rules.append(KeyMapping(key.0, value)) }
                        })) {
                            Text("保留原始规则").tag(UInt64(0))
                            ForEach(keys, id: \.0) { k in Text(k.1).tag(k.0) }
                        }
                    }
                }
            }
            Text("选择与源相同的目标会移除该源的原有映射；保留原始规则则不修改。").font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("取消", action: cancel); Button("保存") { save(profile) }.disabled(profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || profile.rules.isEmpty) }
        }.padding().frame(width: 470, height: 450)
    }
}

private struct ShortcutRecorder: View {
    let save: (Shortcut) -> Void
    let cancel: () -> Void
    @State private var captured: Shortcut?
    @State private var monitor: Any?
    @State private var hint = "请按下 Control + 键，或 Control + Shift + 键"
    var body: some View {
        VStack(spacing: 18) {
            Text("录制快捷键").font(.headline)
            Text(captured?.label ?? hint).font(.title3).monospaced()
            Text("仅在此录制窗口读取组合键，不记录其他应用输入。").font(.caption).foregroundStyle(.secondary)
            HStack { Button("取消", action: cancel); Button("保存") { if let captured { save(captured) } }.disabled(captured == nil) }
        }.padding(24).frame(width: 470, height: 180)
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                guard flags.contains(.control), !flags.contains(.command), !flags.contains(.option), event.keyCode <= 127 else {
                    hint = "需要 Control，不能包含 Command / Option"; return nil
                }
                let functionKeys: [UInt16: String] = [122:"F1",120:"F2",99:"F3",118:"F4",96:"F5",97:"F6",98:"F7",100:"F8",101:"F9",109:"F10",103:"F11",111:"F12",105:"F13",107:"F14",113:"F15",106:"F16",64:"F17",79:"F18",80:"F19",90:"F20"]
                let special: [UInt16:String] = [36:"Return",48:"Tab",49:"Space",51:"Delete",53:"Esc",123:"←",124:"→",125:"↓",126:"↑"]
                let name = functionKeys[event.keyCode] ?? special[event.keyCode] ?? event.charactersIgnoringModifiers?.uppercased() ?? "Key \(event.keyCode)"
                let shift = flags.contains(.shift)
                captured = Shortcut(code: UInt32(event.keyCode), modifiers: shift ? 4608 : 4096, label: "⌃" + (shift ? "⇧" : "") + name)
                return nil
            }
        }.onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
