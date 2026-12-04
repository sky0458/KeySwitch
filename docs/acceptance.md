# 远程输入验收

先退出老版并恢复原 HID；如果不能恢复，重启 Mac 后确认原键位。新版本必须在 Mac mini 上运行。

| 场景 | 期望 |
|---|---|
| 默认模式 | 不启用事件 Tap、不修改任何输入 |
| 远程端按 Alt / Win / Ctrl | 检测器显示收到的 macOS 修饰键码及 flags，不预设协议行为 |
| 默认 Apple 方案 | 收到 Option → Command；Command → Option；Control 保持 |
| 左右 Alt / Win | 左右键码分别映射 |
| Alt+C/V/Tab/Space | 若远端发送 Option，按 Mac Command 对应快捷键工作 |
| Ctrl+C/D | Apple 方案保持 Control |
| 同时按左右修饰键、Shift 或 Control | 组合 flags 保持正确 |
| 按住修饰键切换 | 等释放后执行；超时保留原模式 |
| 按住远程 Alt，连续 Tab 5 次，松开 Alt | Dock 原生切换器持续显示，逐个选中，仅松开 Alt 后提交选择 |
| Alt+Shift+Tab | 反向逐个选择；松开 Alt 后提交 |
| 只按 Tab 或 Alt+C/V | 不出现额外按键；普通复制粘贴保持 |
| 按住 Alt 后紧急关闭 | 已投递 Command 释放，不残留 |
| 连续切换 100 次 | 无残留修饰键 |
| Cmd-click、Option-click、滚动和拖动 | flags 与键盘映射一致 |
| 权限撤销、Tap 超时 | 转换回退，不自动恢复 |
| 睡眠 / 切换登录会话 / 退出 | 停止转换 |
| 关闭检测窗口 | 停止采样，关闭检测且默认模式时不保留 Tap |
| 自定义快捷键冲突 | 保留原注册 |
| 本地键盘 | 启用期间可能被转换，明确告知 |
| 远程软件吞键/Unicode 注入 | 如实记录限制，不虚报支持 |

若检测不到远程修饰键事件，核心方案不满足该客户端，应优先调整客户端键码发送方式，不继续添加外围功能。
