import SwiftUI
import KeySwitchCore
import ServiceManagement

struct SettingsView: View {
    @ObservedObject var model: SessionController
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.authorized {
                VStack(alignment: .leading, spacing: 6) {
                    Text("需要辅助功能授权").font(.headline)
                    Text("点击下方按钮，在系统设置中打开 KeySwitch；若列表没有它，点击 + 添加 Applications 中的 KeySwitch.app。").font(.caption)
                    HStack {
                        Button("立即授权", action: model.requestAccessibility).buttonStyle(.borderedProminent)
                        Button("打开辅助功能") { model.openPrivacy(true) }
                        Button("刷新权限", action: model.refreshPermissions)
                    }
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
            TabView {
                Form {
                    Section("模式") {
                        Toggle("启用远程键盘转换", isOn: Binding(get: { model.enabled }, set: { $0 ? model.activate() : model.stop() })).disabled(model.busy)
                        Text("手动切换当前 macOS 登录会话的输入。启用时，本地键盘也可能受到影响。").font(.caption).foregroundStyle(.secondary)
                        Picker("收到的 macOS 修饰键 → 目标修饰键", selection: Binding(get: { model.mapping }, set: model.setMapping)) {
                            ForEach(ModifierMapping.choices.filter { $0 != .identity }) { m in Text(m.title).tag(m) }
                        }.disabled(model.enabled || model.busy)
                        ForEach(Modifier.allCases) { m in LabeledContent(m.title, value: model.mapping.target(m).title) }
                        Picker("事件拦截位置", selection: Binding(get: { model.position }, set: model.setPosition)) {
                            ForEach(TapPosition.allCases) { p in Text(p.title).tag(p) }
                        }.disabled(model.enabled || model.inspecting || model.busy)
                        Toggle("持续修饰键兼容模式（推荐）", isOn: Binding(get: { model.replay }, set: model.setReplay)).disabled(model.enabled || model.inspecting || model.busy)
                        Text("默认会话入口末端，在系统快捷键处理前尝试重新投递；如无法捕获远程事件可试应用投递层。").font(.caption).foregroundStyle(.secondary)
                    }
                    Section("快捷键") {
                        Picker("切换模式", selection: Binding(get: { model.shortcut }, set: model.setShortcut)) {
                            Text("禁用").tag(Optional<Shortcut>.none)
                            ForEach(Shortcut.functionKeys, id: \.self) { code in
                                if let key = Shortcut(code: code), key != .defaultStop { Text(key.label).tag(Optional(key)) }
                                if let key = Shortcut(code: code, control: true), key.compatible(with: model.mapping) { Text(key.label).tag(Optional(key)) }
                            }
                        }
                        LabeledContent("切换快捷键", value: model.shortcutRegistered ? "已注册" : "未注册 / 禁用")
                        LabeledContent("恢复默认", value: "⇧F11" + (model.stopRegistered ? "" : "（注册失败）"))
                        Text("Shift + F 键不受 Control / Option / Command 交换影响；如键盘使用媒体键，请同时按 Fn。").font(.caption)
                    }
                    Section("启动") {
                        Toggle("登录时启动（默认模式）", isOn: Binding(get: { model.loginStatus == .enabled }, set: model.setLogin))
                        if model.loginStatus == .requiresApproval { Text("请在系统设置的登录项中确认授权").foregroundStyle(.orange) }
                    }
                }.formStyle(.grouped).tabItem { Label("映射", systemImage: "keyboard") }
                Form {
                    Section("会话事件检测") {
                        Toggle("仅检测修饰键事件", isOn: Binding(get: { model.inspecting }, set: model.setInspector))
                        Text("远程按 Alt、Win、Ctrl，再试 Alt+C。只展示修饰键与组合 flags，不记录普通键码、字符、历史或文件。").font(.caption).foregroundStyle(.secondary)
                        LabeledContent("拦截位置", value: model.position.title)
                        LabeledContent("键盘事件 / 修饰键事件", value: "\(model.statistics.keyboard) / \(model.statistics.modifiers)")
                        LabeledContent("转换次数 / 组合键次数", value: "\(model.statistics.converted) / \(model.statistics.combinations)")
                        LabeledContent("重新投递修饰键边沿", value: "\(model.statistics.postedEdges)")
                        if let before = model.statistics.lastBefore, let after = model.statistics.lastAfter {
                            LabeledContent("最近组合 flags", value: String(format: "0x%llX → 0x%llX", before, after))
                        }
                        if let s = model.sample {
                            LabeledContent("类型", value: s.kind)
                            LabeledContent("原始键码", value: describe(s.before))
                            LabeledContent("转换键码", value: describe(s.after))
                            LabeledContent("原始 flags", value: String(format: "0x%llX", s.beforeFlags))
                            LabeledContent("转换 flags", value: String(format: "0x%llX", s.afterFlags))
                            LabeledContent("来源 PID（仅诊断）", value: "\(s.pid)")
                        } else { Text(model.inspecting ? "等待远程修饰键输入…" : "检测已关闭").foregroundStyle(.secondary) }
                    }
                    Section("权限") {
                        LabeledContent("辅助功能（转换所需）", value: model.authorized ? "已授权" : "待授权")
                        HStack {
                            Button("申请辅助功能", action: model.requestAccessibility)
                            Button("打开设置") { model.openPrivacy(true) }
                        }
                        LabeledContent("输入监控（需要时补充）", value: model.inputMonitoring ? "已授权" : "未授权")
                        HStack {
                            Button("申请输入监控", action: model.requestInputMonitoring)
                            Button("打开设置") { model.openPrivacy(false) }
                            Button("刷新", action: model.refreshPermissions)
                        }
                        Text("如果授权后仍不可用，请重新启动应用。锁屏、安全输入和部分远程软件可能绕开会话 Tap。").font(.caption)
                    }
                }.formStyle(.grouped).tabItem { Label("按键检测", systemImage: "waveform.path") }
            }
            Divider()
            Text(model.message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            Button("紧急关闭所有转换") { model.forceDefault("已紧急关闭转换；请释放所有修饰键") }
        }.padding(14).frame(minWidth: 540, minHeight: 450)
    }
    private func describe(_ code: UInt16?) -> String {
        guard let code else { return "—" }
        if let m = Modifier.containing(code) { return "\(code) · \(m.left == code ? "左" : "右") \(m.title)" }
        return "\(code)"
    }
}
