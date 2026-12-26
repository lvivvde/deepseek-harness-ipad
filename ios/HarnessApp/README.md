# DeepSeek Harness App

Swift 包 `DeepSeekHarness` 和 App 外壳。架构见 [ADR 0003](../../docs/adr/0003-native-worker-with-project-linux.md)：官方 Harness 的实验 Web Worker 在 WKWebView 里运行，Swift 是项目文件、只读 Git 和模型请求的唯一权威，Linux 是项目级插件。

[下载 1.1.0 Beta 3 未签名 IPA](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.3)。已有未签名 IPA 时，可直接用[本地自签步骤](../../runtime/release/README.md#签名和安装)生成自己设备的安装包。

## 结构

| 位置 | 内容 |
| --- | --- |
| `App/Sources` | 原生草稿、文件浏览与编辑、命令面板、启动测量、开源许可、WKWebView 宿主（`WebHost`）、回环资源服务（`AssetServer`）、终端辅助键排（`TerminalKeyRow`） |
| `Sources/Core`（`HarnessCore`） | 原生权威 `AppHost`、项目登记、VM 接口（iPad 上是进程内 `EmbeddedMachine`，macOS 上是 Homebrew QEMU 子进程 `QemuMachine`）、插件存储 `PackageStore`、内置验收探针 |
| `Sources/Host`（`HarnessHost`） | 项目网关、Linux 启动与就绪证明、Linux 执行与写租约结算 |
| `Sources/Workspace`（`NativeWorkspace`） | 原生工作区的耐久存储 |
| `Sources/LinuxPlugin` | 私有接口检测、插件阶段和能力声明 |
| `Sources/ModelGateway` | 模型请求的增量流式网关 |
| `Sources/NativeTools` | 原生文件、搜索、图片工具和原生只读 Git 宿主 |
| `Tools/` | 测试用的崩溃和恢复探针 |

没有提交的 Xcode 工程。`runtime/app/build.py` 在 `build/app/<输出>/` 下生成工程，链接这个 Swift 包，并把网页根目录、Linux guest 输入（和 iPad 上的 QEMU 执行器）逐个核对哈希后嵌入。

## 构建

先按 [runtime/README.md](../../runtime/README.md) 准备输入，再在仓库根目录：

```sh
make web
make app     # macOS，未签名，输出 build/app/app/
make ipad    # iPad，未签名，输出 build/app/ipad/
HARNESS_TEST_MODULES="$PWD/build/test-dependencies/harness/node_modules" make test
```

macOS 版用本机的 `/opt/homebrew/bin/qemu-system-aarch64` 跑 Linux，不随包分发。1.1.0 的 iPad 未签名 IPA 约 186 MiB，包内文件展开约 633 MiB，其中只读系统盘 512 MiB。`make ipad` 仅编译 App。完整 IPA 需要另传 [打包选项](../../runtime/release/README.md)。

## 签名并安装到 iPad

以下步骤用于从源码签名，假定已准备网页、guest 和 `build/executor`。安装公开包请用[现成 IPA 重签流程](../../runtime/release/README.md#签名和安装)。签名参数写入私有文件 `build/my-signing.json`。

```json
{"DEVELOPMENT_TEAM": "你的团队 ID", "PRODUCT_BUNDLE_IDENTIFIER": "com.example.harness"}
```

- `DEVELOPMENT_TEAM` 必填；`CODE_SIGN_STYLE`、`PROVISIONING_PROFILE_SPECIFIER` 可选。
- `PRODUCT_BUNDLE_IDENTIFIER` 可选，默认 `org.lvivvde.harness.candidate`。同一个 bundle ID 只能属于一个开发者账号，所以自己构建时换成自己的。
- 其他键一律拒绝。

```sh
python3 runtime/app/build.py --sdk iphoneos --signing-file build/my-signing.json --output build/app/ipad-signed
xcrun devicectl device install app --device "你的设备标识" build/app/ipad-signed/derived/Build/Products/Release-iphoneos/DeepSeekHarness.app
```

签名的 iPad 构建还会写出 `build/app/ipad-signed/DeepSeekHarness.ipa`，只给自己装（比如用 Xcode 的 Devices 窗口拖进去），不要公开发布。

若遇到 "No Accounts"，先用 Xcode 打开生成的 `build/app/ipad-signed/project/DeepSeekHarness.xcodeproj`，选上团队运行一次，生成描述文件，之后命令行就能复用。构建收据在输出目录的 `build-safe.json`。

## 使用

**开发分支的草稿恢复**（公开 Beta 3 尚未包含）。输入后稍停，App 默认会在本机保存最近 5 个会话的未发送文字。收起键盘，点底部「找回」或时钟图标，检查预览后选择「恢复到原生草稿」。原生草稿已有内容时须先处理。核对目标会话后可再放入工作台，发送仍由你决定。

每条最多 64 KiB，超过上限保留前一次完整副本。附件和未确认的输入法候选词请另行保留。清空工作台输入框会移除对应副本。可单独删除一条，也可在「运行状态」关闭「在本机保留工作台草稿」并删除全部工作台副本。原生草稿、上次放入的副本和聊天记录分别管理。请在模型设置中输入密钥，避免将凭据写进聊天草稿。

原生草稿读取失败时，App 暂停编辑和恢复。点「重试读取」可重新读取原稿。工作台草稿副本无法读取时，可在「运行状态」里重试。只有确认不再需要这些副本时才选择关闭并清除。

- 启动先显示 iPad 原生输入框。正在编辑或存在本地草稿时保持原生页面。可在「运行状态」选择启动时始终停留在草稿页。放入会话时只写入空白且可编辑的官方输入框，用户确认后自行发送。本地保留最近一次已放入的文本，可点「本地草稿」恢复或删除。
- 方框铅笔、文件夹、终端、运行状态四个按钮对应 ⌘⇧E、⌘O、⌘⇧K、⌘⇧I。可在当前项目或其他工作区操作普通 UTF-8 文件（最大 512 KiB）。可经「文件」导入或导出副本。保存按版本核对，外部已更改时可另存。
- 原生「运行命令」指明实际绑定工作区，支持最长 120 秒的单条命令和取消。在「运行状态 → Linux → 下次启动」选择另一个工作区后，当前命令不会被重定向。下次完整重启时生效。
- 打开工作台后是官方 Harness 界面，左侧栏有新会话、插件和工作区列表，下方输入框选模型和工作区内修改；终端、文件面板和插件管理也都在里面。
- 第一次启动自动建好“默认工作区”（启用 Linux 插件）。在工作区选择器里点“新建文件夹”再打开，就是一个新项目。
- API Key 在官方的首次提示或“设置 → 模型”里输入。Key 只交给 Swift、只留在内存，App 重启后重新输入。
- 开发分支把工具放在工作台下方的独立栏，窄窗口可只显示图标。公开 Beta 3 的工具悬浮在右下角。底部停靠的全键盘展开时工具收起，终端辅助键有单独一行。只剩拼音快捷栏时可点「拼」再选「显示键盘」。详见[键盘与中文输入复测](../../docs/validation/issue23-keyboard.md)。
- 从 Beta 2 起，用原生网络接口读取公开网页，用工作区里的 Linux 克隆和拉取项目。网页请求和 Git 均不携带模型 Key。遇到网页工具报错或 Git 连接中断，可查阅[联网复测与排查](../../docs/validation/ipad-network.md)，其中列出了 Beta 1 与 Beta 2 的差异。
- 右下角的运行状态按钮（macOS 也可以用菜单“运行状态…”，⌘⇧I）打开运行状态：会话保存、Linux 状态、开发服务器预览和每个项目的能力声明。需要处理时按钮变成橙色警示。
- 数据在 App 自己的 Application Support 下；`HARNESS_CANDIDATE_ROOT` 启动环境变量可以把数据根指到别处（只用于验证）。

已验证和未验证的项目见 [开发交接](../../docs/agents/handoff.md)。
