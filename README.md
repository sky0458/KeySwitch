# KeySwitch — 远程键盘转换 v0.2.3

安装在被控端 Mac mini。远程端的 Windows 布局键盘通过 VNC 或其他远程工具输入，KeySwitch 在当前 macOS 登录会话的 CGEventTap 层转换修饰键。不是本地物理键盘管理器；不使用 IOKit、hidutil、设备 ID，不修改系统键位。

## 使用
1. 将 app 安装到 Applications，启动。默认不启用事件转换。
2. 首次启用自动请求辅助功能并打开系统设置。若列表没有 KeySwitch，点击 + 添加 /Applications/KeySwitch.app 并打开开关；返回程序再次启用。输入监控独立显示，仅在 Tap 创建失败或确有需要时补充，必要时重启 app。系统提示可能不会重复弹出。
3. 默认会话入口末端（session tail），也可关闭转换和检测后选 session tail/head。仅一个 Tap 转换，避免重复交换。打开按键检测，从远程端依次按 Win、Alt、Ctrl，再试 Alt+C；检查键盘事件、转换计数和组合 flags。MAC? 表示尚未观测到任何转换。
4. 默认 Apple 方案交换收到的 Option 与 Command；若远程工具已经转换，保持默认模式。也可配置 Control 与 Command 交换或其他一一对应排列。
5. 左键或 Shift+F12 切换；Shift+F11 恢复默认，右键可紧急关闭。支持配置 Shift / Ctrl+Shift + F1–F12（避开已占用快捷键及会被映射的 Control）。
6. 设置可选登录启动，但每次启动都保持默认模式。

## 约束
- 转换会话级键盘事件及鼠标点击/拖动/滚动的修饰键 flags，保留左右键码、普通键码、事件类型、其他 flags。
- 不可靠地推断事件来自哪个远程软件；启用期间本地键盘也可能改变。若远程客户端截获某个键、直接发 Unicode 文本、使用绕过该 Tap 的路径，不能保证转换。
- 普通模式无事件 Tap，除非用户打开按键检测。检测展示最近修饰键或组合 flags 及事件计数，无普通键码、文字、历史、文件或联网。退出、睡眠或切换会话立即停用。正常切换只等待受映射修饰键释放，不因普通键漏发 keyUp 阻塞。强制停用时请释放全部按键；系统异常情况下无法保证第三方输入服务状态。
- 老版本曾修改系统 HID：若安装过，请先在老版本恢复原映射并退出；否则重启 Mac 并确认键位。新版本不读取或修改旧 HID 事务，也不覆盖旧配置。
- macOS 14+，Apple Silicon / Intel。无 root、第三方驱动、网络；ad-hoc 签名未公证。
- CI 验证纯逻辑、编译、覆盖率、DMG、签名及架构，真实远程输入路径必须由用户在 Mac mini 验收。

Apple 会话事件 Tap: https://developer.apple.com/documentation/coregraphics/cgeventtaplocation/cgsessioneventtap
\n持续修饰键兼容模式默认开启：维护显式修饰键按下/释放状态，重新投递 flagsChanged 与键盘事件到 CGHIDEventTap，使用本进程标记避免再次转换。仅改写模式可作为备选。退出/紧急恢复释放本程序输出的修饰键。若远程客户端真的在每次 Tab 后发送 Alt 释放，则服务端无法获知物理键仍按住，须修复客户端；不使用延时猜测或自动锁住 Command。真实 Dock 切换器必须在 Mac mini 上测试。\n