# iPad 安装包的独立 UI 验收

将 [AcceptanceUITests.swift](AcceptanceUITests.swift) 加入本地独立的 iOS UI Test target，使用 Xcode 的 XCTest。目标为同一检出版本构建并已安装的开发版 App，测试工程不替换它。Beta 3 及更早的包不含工作区备份和网络检查等入口，复核旧包请用同一标签的测试。

**测试会结束并重开 App。** 先保存项目、会话和未发送的文字，确认 Linux 命令已停止。用中文界面，一次只对一个设备串行运行。测试不调用模型，也不配置 API Key。真机连接先按[只读检查](../../../docs/validation/ipad-device-automation.md#先只读连接)核对目标。

## 隔离数据

- `HARNESS_TEST_BUNDLE_ID` 为自己签名时的 Bundle ID。缺省为仓库默认值。
- `HARNESS_TEST_ROOT` 为本机本次安装的 App 数据容器中独立的 `tmp/<独立验收目录>/test-native` 绝对路径，重新安装后须重新解析容器。测试会拒绝不符合目录结构的参数，并为每个测试再创建 UUID 子目录。不要使用工作区或正式数据目录。目录和环境由本地验收脚本传给测试进程。
- 在 `.xctestrun` 中使用 `UseUITargetAppProvidedByTests`，测试绑定 `XCUIApplication(bundleIdentifier:)`。安装和签名信息、`.xctestrun`、截图、设备日志与 `.xcresult` 只保存在忽略的 `build/`。

## 工作区备份与网络检查

- `testProjectBackup` 在 App 内保存文本并创建本机备份。重启后检查导入和导出入口，把副本恢复为新工作区，再从新项目读回原文。该用例不打开系统文件选择器。
- 仅在模拟器上，`testRestoreBackupWhenTheOnlyProjectCannotOpen` 和 `testRestoreBackupWhenTheProjectRecordCannotBeRead` 分别让本次测试的项目状态或登记文件无法读取，验证可恢复到新项目，原目录中的内容保持原样。
- `testNetworkStatusSeparatesTheModelWebAndLinuxWithoutStartingACheck` 只确认三个通道分开显示，网页仍为「尚未检查」。实际联网时按[网络检查](../../../ios/HarnessApp/README.md#网络检查)分别记录原生网页响应和 Linux 远端查询结果。

另行手动验证系统「文件」时，只用不含凭据的合成项目。将本机备份导出到指定测试目录，取消一次选择，再从已导出的 `.dshbackup` 恢复到不同名称的项目。重开后核对原项目和新项目的内容。验证删除本机副本时，检查两个项目和导出文件都仍存在。按文件提供商分别记录结果。

## 键盘、草稿和文件

- `testWorkbenchDockedKeyboard` 使用底部停靠的系统全键盘。先断开模拟器的硬件键盘转发，选择含英文字母的键盘布局。测试从空会话单击输入，点屏幕上的字母键、转到竖屏再转回横屏、收起后再唤起，检查侧栏底边、编辑器和发送按钮，不发送消息。唤起前和收起后，原生工具必须可点且不遮住工作台。拼音联想、终端中断和实际命令另用[真机检查](../../../docs/validation/issue23-keyboard.md)。
- 模拟器的 `testWorkbenchSessionSearchWithDockedKeyboard` 横屏点开「搜索会话」，核对输入框展开、屏幕字母键和已有会话行均可点。键盘展开时同时检查新建、侧栏开关、插件和设置的可点性，确认新建与开关不重叠。收起键盘后复查原生工具、相应会话和设置。在 mini 上可以复现旧版只露半行工作区的问题。
- 模拟器用 `testWorkbenchHistoryOpensOnFirstTap` 在同一独立工作区中用本机拒绝生成两条有内容的历史，不配置密钥。横屏展开全键盘，逐行检查菜单、归档和置顶的尺寸与可点性，两行都应在「设置」上方。交替单击标题，输入前先核对主区标题、原消息和本地提示。确认这两条短消息的正文各自可见，位于标签下方和错误提示上方。在两条会话中分别输入不同文字，切回后各自保留。打开消息、输入完成、切回并找回原稿后，都检查屏幕字母键可点、键盘全宽且底边与窗口底边相差不超过 3 点。最后主动收键，核对全键盘消失、原生工具可点，再次检查当前会话的正文和草稿。每次检查顶部标题与侧栏开关可见，「设置」距工作台底边的变化不超过 3 点。`testWorkbenchWorkspaceTogglesOnFirstTap` 分别单击工作区名称收起和展开，检查菜单和新建会话入口。两项都不点归档或删除。
- 模拟器的 `testWorkbenchFloatingKeyboard` 从竖屏缩小键盘，横竖屏切换后恢复全尺寸，核对文字、输入框可点、底部高度与初始值相差不超过 3 点，并确认浮动时不显示展开键盘的提示。`testNativeKeyboardShortcuts` 模拟四组快捷键，检查帮助页与已有草稿。实体键盘、语音和输入法切换需另测。
- `testWorkbenchPinyinShortcutClearance` 仅用于真机。先展开停靠拼音键盘，输入拼音但暂不选字，转为竖屏再转回横屏，用右下角按键收起。若系统保留快捷栏，从收键按键动作结束起按 0、1、3、6 秒采样，记录实际用时。逐次检查提示可见、快捷栏图标和工具可点且互不遮挡。再点一次输入框。全键盘已展开时记录 `docked`。若仍只有快捷栏，再查一次提示和工具，单击原生草稿按钮，等原生编辑器出现后记录 `draft_opened`。用例会标明未复现或缺少前置条件的情况，跳过时不计通过。
- 手动检查只剩快捷栏的情况时，记录输入法、键盘连接方式和转屏顺序。确认工作台底栏出现「显示键盘」提示，输入焦点和文字保留。点「拼」或键盘图标后选择「显示键盘」，再点一个屏幕按键，确认文字确实进入编辑器。未复现时单独注明。
- `testWorkbenchMissingKey` 在独立测试目录中跳过密钥配置，向本地工作台提交固定测试文本。确认本地拒绝后聊天显示「设置 → 模型」入口提示，且不会误报密钥无效。再从「轨迹」打开第一个请求，验证竖屏详情的简短提示。该用例不需要付费模型。
- `testWorkbenchDraftRecovery`、`testWorkbenchDraftErased`、`testWorkbenchDraftDoesNotReplaceNative` 和 `testWorkbenchDraftRecoveryOptOut` 验证工作台文字跨进程恢复、清空、保护已有原生草稿、删除与关闭保存。`testWorkbenchMissingKey` 还会检查提交后重启没有残留的恢复入口。
- 仅在模拟器上，`testUnreadableNativeDraftBlocksRecovery` 和 `testOversizeDraftWarningWhileEditing` 在本次独立测试子目录中放入损坏或超长的原生草稿，验证旧稿保护和键盘展开时的提醒。长文用例还会在竖屏、横屏下检查输入区和发送按钮，轻触软键盘确认按键进入编辑区，不发送。测试不使用剪贴板。
- `testNativeDraft`、`testNativeFiles` 和 `testNativeNotices` 覆盖草稿保存和交接、上次副本恢复、文件修改和重读、离线许可搜索和正文查阅。上述用例及键盘用例也可使用默认 CoreSimulator 数据目录下测试 App 自己的 `tmp/<独立验收目录>/test-native`。首次使用提示只选择继续或稍后配置。创建文本时，等编辑区位置稳定后单击，核对文件名与正文再保存。重开时等文件行可点，再检查原文。文件测试不浏览系统「文件」中的个人资料。
- `testNativeNotices` 需要应用内的离线声明。重签现成发行包会保留这些文件。[直接从源码签名](../../../ios/HarnessApp/README.md#签名并安装到-ipad)时，需通过 `--notices` 传入同版声明目录。

## 真机命令与收尾

- 真机上用 `testNativeCommands`、`testNativeStop` 检查命令、实际执行与取消。前者让 Bash 从 UTF-8 字节还原一个汉字并断言其长度为 1，避免依赖运行器的输入法。
- `testNativeCommandSurvivesOneMinute` 在同一条命令中等待 63 秒再运行 Git，验证运行超过一分钟时命令仍能完成。未测两分钟的超时边界。此项离线运行，与 GitHub 的连通性分开验收。
- 完成后只移除本次的临时验收目录和独立运行器，再按常规方式启动 App。保留用户 App、项目和同级临时目录。清理单个子目录时不要使用 `--remove-existing-content true`。详细说明见[设备自动化记录](../../../docs/validation/ipad-device-automation.md)。
