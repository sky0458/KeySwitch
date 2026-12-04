# KeySwitch

macOS 原生菜单栏键盘映射工具 · v0.2.0

首次运行保持现有映射。右键菜单选择具体 HID 键盘服务，左键或 Control+Shift+F12 切换已选方案，Control+Shift+F11 恢复全部受管映射。

## 功能
- Apple Win/Alt 交换与自定义左右修饰键、Caps Lock、Escape 单键映射。
- 多设备独立配置和恢复事务；正常退出恢复原始映射。
- 保存设备身份及本机 boot-scoped binding，监听连接/移除和唤醒事件。
- 唯一高可信 Bluetooth 设备可选择自动重连恢复；USB 接收器或标识不可靠时要求手动确认。不会根据厂商型号猜测设备。
- SwiftUI 设置窗口、快捷键录制（Control 或 Control+Shift）、登录启动（默认关闭）、JSON 导入导出与诊断。
- 无 root、驱动、常驻按键监听、第三方运行时及网络请求；需要输入监控授权。

## 安装
macOS 14+，Apple Silicon / Intel。Actions 提供 universal DMG 与 SHA256。ad-hoc 签名，未 Apple 公证；系统可能阻止打开，仅在确认可信来源后通过系统设置允许打开。不要关闭 Gatekeeper。

1. 安装到 Applications，启动 KeySwitch。
2. 右键菜单授权输入监控，必要时重新启动。
3. 选择 Windows 布局的目标键盘，左键或快捷键切换。
4. 右键设置管理设备、方案、快捷键和诊断。未知键盘不自动改键。

## 安全与恢复
配置位于 ~/Library/Application Support/KeySwitch/configuration.json；本机连接绑定独立保存在 bindings.json，事务在 transactions/。v0.1.0 recovery.json 会在启动时迁移。异常退出后优先恢复旧事务，不自动启用新方案。映射写前落盘、写后验证，检测外部修改时保留恢复记录并拒绝覆盖。单实例锁保护事务文件。HID 不提供原子 compare-and-set，与其他改键工具同时写入仍存在竞争。
设备离线不等于服务消失，只有独立 registry 查询确认服务已移除才清理事务。权限问题、读写错误均保留记录。导出配置含设备识别信息，不含本机绑定或事务；导入禁用自动应用。诊断日志在 ~/Library/Logs/KeySwitch，不记录按键内容及序列号。

## 构建与验收
swift test --enable-code-coverage；bash scripts/package.sh；bash scripts/verify-package.sh。
CI 检查核心覆盖率、双架构、签名、DMG 和 SHA256。真机验收参见 docs/v0.2.0.md；不将 CI 成功视为真实 HID、蓝牙或授权验证。无应用级快捷键翻译。
