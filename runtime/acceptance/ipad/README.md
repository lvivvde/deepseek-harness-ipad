# iPad 安装包的独立 UI 验收

`AcceptanceUITests.swift` 加入本地独立的 iOS UI Test target，使用 Xcode 的 XCTest。以已安装的开发版 App 为目标，不让测试工程替换它。对正在使用的 App 运行测试会结束该进程，先完成或保存进行中的操作。一次只对一个测试设备串行运行。测试使用中文界面，不请求模型或配置 API Key。

- `HARNESS_TEST_BUNDLE_ID` 为自己签名时的 Bundle ID。缺省为仓库默认值。
- `HARNESS_TEST_ROOT` 为本机本次安装的 App 数据容器中独立的 `tmp/<独立验收目录>/test-native` 绝对路径，重新安装后须重新解析容器。测试会拒绝不符合目录结构的参数，并为每个测试再创建 UUID 子目录。不要使用工作区或正式数据目录。目录和环境由本地验收脚本传给测试进程。
- 在 `.xctestrun` 中使用 `UseUITargetAppProvidedByTests`，测试绑定 `XCUIApplication(bundleIdentifier:)`。安装和签名信息、`.xctestrun`、截图、设备日志与 `.xcresult` 只保存在忽略的 `build/`。
- `testWorkbenchDockedKeyboard` 使用底部停靠的系统全键盘。先断开模拟器的硬件键盘转发，选择含英文字母的键盘布局。测试从空会话单击输入，点屏幕上的字母键、转到竖屏再转回横屏、收起后再唤起，检查侧栏底边、编辑器和发送按钮，不发送消息。唤起前和收起后，原生工具必须可点且不遮住工作台。拼音联想、终端中断和实际命令另用[真机检查](../../../docs/validation/issue23-keyboard.md)。
- `testWorkbenchMissingKey` 在独立测试目录中跳过密钥配置，向本地工作台提交固定测试文本。确认本地拒绝后聊天显示「设置 → 模型」入口提示，且不会误报密钥无效。再从「轨迹」打开第一个请求，验证竖屏详情的简短提示。该用例不需要付费模型。
- `testWorkbenchDraftRecovery`、`testWorkbenchDraftErased`、`testWorkbenchDraftDoesNotReplaceNative` 和 `testWorkbenchDraftRecoveryOptOut` 验证工作台文字跨进程恢复、清空、保护已有原生草稿、删除与关闭保存。`testWorkbenchMissingKey` 还会检查提交后重启没有残留的恢复入口。
- 仅在模拟器上，`testUnreadableNativeDraftBlocksRecovery` 和 `testOversizeDraftWarningWhileEditing` 在本次独立测试子目录中放入损坏或超长的原生草稿，验证旧稿保护和键盘展开时的提醒。长文用例还会在竖屏、横屏下检查输入区和发送按钮，轻触软键盘确认按键进入编辑区，不发送。测试不使用剪贴板。
- `testNativeDraft`、`testNativeFiles` 和 `testNativeNotices` 覆盖草稿保存和交接、上次副本恢复、文件修改和重读、离线许可搜索和正文查阅。上述用例及键盘用例也可使用默认 CoreSimulator 数据目录下测试 App 自己的 `tmp/<独立验收目录>/test-native`。首次使用提示只选择继续或稍后配置。文件测试不浏览系统「文件」中的个人资料。
- 真机上用 `testNativeCommands`、`testNativeStop` 检查命令、实际执行与取消。前者让 Bash 从 UTF-8 字节还原一个汉字并断言其长度为 1，避免依赖运行器的输入法。
- `testNativeCommandSurvivesOneMinute` 在同一条命令中等待 63 秒再运行 Git，验证 Linux 不会提前截断原生命令面板承诺的两分钟。此项离线运行，与 GitHub 的连通性分开验收。
- 完成后使用常规方式启动 App，移除本次的临时验收目录与独立运行器。不要删除 App、用户项目或整个 `tmp`。详细说明见[设备自动化记录](../../../docs/validation/ipad-device-automation.md)和[本次验收](../../../docs/validation/native-startup-ipa.md)。
