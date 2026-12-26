# iPad 安装包的独立 UI 验收

`AcceptanceUITests.swift` 加入本地独立的 iOS UI Test target，使用 Xcode 的 XCTest。以已安装的开发版 App 为目标，不让测试工程替换它。对正在使用的 App 运行测试会结束该进程，先完成或保存进行中的操作。一次只对一个测试设备串行运行。测试使用中文界面，不请求模型或配置 API Key。

- `HARNESS_TEST_BUNDLE_ID` 为自己签名时的 Bundle ID。缺省为仓库默认值。
- `HARNESS_TEST_ROOT` 为本机本次安装的 App 数据容器中独立的 `tmp/<独立验收目录>/test-native` 绝对路径，重新安装后须重新解析容器。测试会拒绝不符合目录结构的参数，并为每个测试再创建 UUID 子目录。不要使用工作区或正式数据目录。目录和环境由本地验收脚本传给测试进程。
- 在 `.xctestrun` 中使用 `UseUITargetAppProvidedByTests`，测试绑定 `XCUIApplication(bundleIdentifier:)`。安装和签名信息、`.xctestrun`、截图、设备日志与 `.xcresult` 只保存在忽略的 `build/`。
- 运行 `testNativeDraft`、`testNativeFiles`、`testNativeCommands`、`testNativeStop`、`testNativeNotices`。测试覆盖草稿保存和交接、上次副本恢复、文件修改和重读、命令文本、实际执行与取消、离线许可查阅。首次使用提示只选择继续或稍后配置。文件测试不浏览系统「文件」中的个人资料。
- `testNativeCommandSurvivesOneMinute` 在同一条命令中等待 63 秒再运行 Git，验证 Linux 不会提前截断原生命令面板承诺的两分钟。此项离线运行，与 GitHub 的连通性分开验收。
- 完成后使用常规方式启动 App，移除本次的临时验收目录与独立运行器。不要删除 App、用户项目或整个 `tmp`。详细说明见[设备自动化记录](../../../docs/validation/ipad-device-automation.md)和[本次验收](../../../docs/validation/native-startup-ipa.md)。
