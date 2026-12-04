# KeySwitch

原生 macOS 菜单栏键盘映射切换工具 · v0.1.0

## 功能

- 默认模式完全保留系统现有键位。首次运行不会写入 HID 映射。
- 手动选择一个键盘服务，切换 Apple 模式：左 Win/GUI ↔ Alt、右 Win/GUI ↔ Alt，左右独立开关。
- 菜单栏点击或右键菜单切换；默认全局快捷键 Control + Shift + F12，可选其他预设或关闭。
- 保留其他键的映射；对选中键盘进行写前备份、写后验证、退出恢复。
- 不需要常驻事件 tap、第三方驱动或 root；需要系统输入监控授权。
- 不采集按键、无联网功能。使用 OSLog 记录操作结果，不记录实际输入。

## 安装

支持 macOS 14+，Apple Silicon / Intel。GitHub Actions 的 macOS CI 产物包含 universal DMG 和 SHA256。
当前采用 ad-hoc 签名，未进行 Developer ID 签名或 Apple 公证；系统可能阻止打开。
仅在确认来源可信后，通过系统设置的安全提示允许打开，不建议关闭 Gatekeeper。

1. 安装到 Applications，启动 KeySwitch。
2. 在菜单中授权输入监控，必要时重启程序。
3. 从目标键盘菜单显式选择 Windows 布局键盘（不要选内置键盘）。
4. 选择 Apple 映射或按快捷键；空格旁的 Alt 成为 Command。
5. 再次切换或退出时恢复操作前的映射。

默认快捷键只使用 Ctrl/Shift，不受 Win/Alt 交换影响。若功能键被媒体键占用，按 Fn 或改用字母快捷键。

## 恢复策略与限制

恢复记录位于 ~/Library/Application Support/KeySwitch/recovery.json。
异常退出后再次启动会尝试恢复，绝不会自动重新启用 Apple 模式。
检测到第三方修改、键盘断开、权限撤销或写入失败时保留记录，不盲目覆盖。
如果服务消失且无法恢复，重启 Mac 后再次运行即可清理旧 boot session 的记录。
不要手动清空全部 HID 映射，否则可能丢失原有自定义键位。

系统 HID API 不提供原子 compare-and-set；其他改键程序同时写入仍可能产生竞争。
恢复只覆盖本工具已验证的映射，不保证其他并发改键工具的安全性。单实例文件锁避免两个 KeySwitch 进程同时修改恢复日志。
v0.1.0 不自动识别重连后的新设备 ID，不自动重新应用映射，不做应用级快捷键翻译。
左右映射是独立交换而非任意逐键编辑；快捷键支持预设而非任意键录制。
首次选择键盘按当前服务 ID，不跨重启持久化设备选择。
未连接真实外接键盘的 CI 仅验证纯逻辑、编译、打包，不代表真实 HID/TCC 验证通过。

## 开发

`swift test` 执行纯逻辑测试；`bash scripts/package.sh` 生成通用架构 DMG。
Swift Package Manager，无第三方依赖。HIDBridge 是薄 Objective-C 桥，避免系统 C/CF 接口的 Swift 导入差异。

- KeySwitchCore：映射计划、备份、恢复、冲突保护。
- HIDBridge：按 registry ID 精确定位 HID 键盘服务，读取及写入 UserKeyMapping。
- KeySwitch：AppKit 菜单、Carbon 全局快捷键、授权、OSLog。
- Tests：映射及恢复单测，mock 后端不修改真实键位。

参考 Apple TN2450: https://developer.apple.com/library/archive/technotes/tn2450/
