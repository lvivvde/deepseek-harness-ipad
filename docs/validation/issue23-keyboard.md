# #23 键盘、中文输入法与前后台验收

对应 [#23](https://github.com/lvivvde/deepseek-harness-ipad/issues/23) 中的交互项。10 月记录来自候选 App，12 月另在正式界面和 Beta 1 重签包上复测了部分场景。插件见 [插件安装验收](issue23-plugins.md)，预览与 HMR 见 [预览与 HMR 验收](issue23-preview-hmr.md)。

## 2026 年 10 月的实现

- **终端辅助键：** 官方终端窗格聚焦并且软键盘弹出时，键盘上方出现一排键：Esc、Tab、Ctrl（粘滞，只作用于下一个字母）、方向键和 `| ~ / -`。
  - 键通过官方终端窗格自己的输入通道写入，只在终端可写时生效。这个通道由 `prepare.mjs` 的 `patchTerminalClient` 加到 `dsh-client-ui-sidebar-terminal` 的副本里。
  - 输入法组字期间所有键都停用，Ctrl 也会清掉；输入法上屏的文字不改写。
  - 外接硬件键盘时只剩快捷栏，键排不出现。
  - 当前实现见 [`TerminalKeyRow.swift`](../../ios/HarnessApp/App/Sources/TerminalKeyRow.swift)（验收时为 [`CandidateKeyRow.swift`](https://github.com/lvivvde/deepseek-harness-ipad/blob/1290821f4f3930748df6dad84555c6e703a80d23/ios/HarnessApp/CandidateApp/Sources/CandidateKeyRow.swift)）。
- **网页进程被系统结束：** 系统在后台回收网页进程时，Worker 随之结束。当时的 `CandidateWebHost` 从本地资源服务重新加载页面，Worker 按任何一次启动那样从最近的检查点恢复；检查点之后的工作不保留。日志记 `webcontent-terminated`。

## 2026 年 10 月的结果

| 项目 | iPad（r28） |
| --- | --- |
| 终端辅助键：Esc、Tab、Ctrl+C、方向键 | 通过（2026-10-20） |
| 中文输入法：聊天框和终端里输入中文，不丢字，组字时回车不发送 | 通过（2026-10-20） |
| 切到后台再回来：草稿和终端内容仍在 | 通过（2026-10-20） |
| 模型回答期间切到其他 App 约 10 秒再回来 | 通过（2026-10-21） |
| 回答中途停止后重发同一问题：只回答一次，不卡住 | 通过（2026-10-21） |
| 项目 A 还在准备时打开项目 B：状态清楚，不重复启动，App 不卡 | 通过（2026-10-21） |
| 外接硬件键盘 | 未测 |

以上都由用户在设备上操作并报告；2026-10-21 这几项时 iPad 未连接，没有拉取容器证据。`make test-candidate`、`make check` 通过；`make candidate-app` 构建完成。

## 正式界面与 1.1.0 复测（2026-12-13）

正式工作台使用 r31b 在 iPad 上复测了拼音选词、Shift+回车换行和空闲时切换前后台。转发按键不验证实体键盘。Beta 1 重签包另用 XCUITest 检查了原生输入、重启恢复和交给工作台继续编辑。文件保存与重开复测通过，重复自动化中曾出现等待软键盘动画超时。详见[真机验收](native-startup-ipa.md)和[正式界面回归](../agents/handoff.md)。

## 未验证

- 外接硬件键盘。
- 网页进程被系统结束后的重新加载：无法主动触发，只有代码路径。
- 语音输入法切换。
