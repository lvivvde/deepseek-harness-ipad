# 开发交接

最后更新于 2026-12-13（北京时间）。本文件记录当前状态、约束和资产入口。任务状态以 GitHub Issues 为准，过往过程见 Git 历史和验收记录。2026-10-21 之前的详细交接在提交 `111817f` 的本文件里。

## 开始工作

1. 读根 `CONTEXT.md`、相关 `docs/adr/`，检查 `git status --short`、当前分支和最新提交。保留已有未提交改动。
2. 查 `gh pr list --state open` 和下表的 Issues。已有待合并分支时先继续该分支；每个 PR 合并都另获用户同意。
3. 真机任务读 [真机自动化](../validation/ipad-device-automation.md)；先用只读 `probe` 确认连接，减少用户交互。
4. 完成后更新本文件的状态、验证和下一步；原始日志、设备、签名参数留在忽略的 `build/`，公开文档只记脱敏结果。

## 当前状态

2026-12-13，`codex/native-startup-ipa`，**1.1.0 (2)**，提交 `fa1f4c7` 对应已公开的预发布版 [v1.1.0-beta.1](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.1)。发布、安装、签名与对应源码步骤以[本版指南](../../runtime/release/README.md)为准。分支基于 `e86c3d1`，不直接改 main。阅读[验收记录](../validation/native-startup-ipa.md)了解测量限度与复现条件。

- iPad 先显示原生草稿，Swift 在后台打开工作区，Linux 准备和官方 Worker 启动并行。空白且未交互时自动转入官方页面，可在运行状态内设置默认停留。原生操作包括草稿确认交接与手动恢复、工作区新建和切换、UTF-8 文本编辑和系统「文件」导入导出、命令与取消、下次启动绑定的 Linux 项目、离线许可页。
- 用公开未签名包重签、解包验签、真机覆盖安装。9 次启动中位数为原生输入框挂载 69 ms、工作台编辑器就绪 1,127 ms，同一项目 Mac 版为 1,274 ms。冷启动 Linux 约 9.8 秒。Vite 预览、5 次 HMR、双向文件可见、终端、取消、故障后原生写入、DNS、Git 和 npm 通过。独立 HTTPS 探针偶有超时，重复键盘自动化也有 XCTest 等待动画超时，详见验收。
- 系统盘已从 1,024 MiB 减到 512 MiB，移除重复 Harness。`initramfs.gz` 构建时展开为 cpio，每次运行私下追加临时 token。自建 QEMU、GLib 和 libslirp 取代旧 UTM SE 预编译闭包。参见[分发组件](../design/distribution-components.md)。
- 默认构建命令、`make doctor`、`make check` 和指定依赖的 `make test` 通过（305 项，另跳过 1 项可选联网测试）。固定插件版本、读取真实 Worker 模块表后，单独运行联网测试 17 项通过。
- GitHub 发布页与安装指南可匿名访问。已对照 10 个资产的名称、大小和 SHA-256，匿名下载并逐字节核对三个安装文件，另在独立目录重建 IPA。标签保留在发布提交，之后仅更新验收与交接。原有执行器归档草稿未修改。
- iPad 已清理本轮隔离测试目录，装回正式重签包并正常启动，独立测试运行器已移除。个人 IPA 内 892 个文件与装机目录逐一相同。
- 本轮未使用用户的模型凭据。上一次真实对话与插件安装卸载证据列在下方 r31b 记录。

## 合并基础（截至 2026-10-21）

只有一个 App：**DeepSeek Harness**，bundle ID `org.lvivvde.harness.candidate`（沿用，覆盖安装保留数据）。架构见 [ADR 0003](../adr/0003-native-worker-with-project-linux.md)：官方 Worker 在 WKWebView 中运行，Swift 是唯一权威，Linux 是项目级插件，在 App 进程内的 QEMU 里运行。结构和签名见 [App 说明](../../ios/HarnessApp/README.md)，构建输入见 [runtime/README.md](../../runtime/README.md)。

[单一 App 方案](../design/single-app-plan.md)第 1 步（分支 `feat/single-app`）已合并：删掉旧正式 App、研究 App 和原型，纯改名为 `HarnessCore`、`runtime/app`、`build/app`，版本 1.0.0。落盘或设备上的名字不改：bundle ID、`candidate-lock.json`、`config/candidate-installation.json`、`HARNESS_CANDIDATE_*` 启动环境变量、Worker 帧和挂接点的 `candidate*` 标识、guest 里的 `.plan500-identity` 和 `/run/plan500*`。`make` 只剩 `doctor`、`check`、`test`、`web`、`app`、`ipad`；设备工具只剩只读 `scripts/device.py probe`。

正式界面（分支 `feat/official-ui`，[PR #73](https://github.com/lvivvde/deepseek-harness-ipad/pull/73) 已于 2026-10-21 合并）：用户要求和 Mac 上的 DeepSeek Harness 一样的正式界面。

- 整窗就是官方网页界面（左侧栏新会话、插件、工作区列表；输入框带模型选择和“工作区内修改”）。自建的 SwiftUI 侧栏删掉，运行状态（会话保存、Linux、预览、能力声明）挪到右下角小圆按钮的表单里，macOS 菜单“运行状态…”（⌘⇧I）。界面文字中文。
- 第一次启动自动建“默认工作区”（启用 Linux），启动时打开全部项目再显示网页。
- 官方工作区选择器的浏览后端被包装：根是 `/dsh/workspace`，列出原生项目；“新建文件夹”就新建一个原生项目（启用 Linux）。`registry.resolveByPath` 对还没打开的项目返回 undefined，否则官方会报 `ENOENT: no open project, realpath`。
- 官方首次提示和“设置 → 模型”写 Key 时经 `credentials.set` 交给 Swift（`model-key`），Worker 只留占位值，见 ADR 0003。
- 官方侧栏在页面宽度小于 1024 px 时收成图标条；macOS 窗口被遮挡时 CSS 动画暂停，后台截图里侧栏文字是空的，前置窗口就正常，不是缺陷。
- macOS 上 `make app` 通过，桥接测试 23/23。前置窗口可见完整侧栏，能自动建默认工作区。选择器可列出项目，新建文件夹后可立即打开，重启后项目都在。运行状态表单正常，Linux 绑定到项目。此前 macOS 验收中，Key 输入只由单元测试覆盖。
- iPad 已用 `e86c3d1` 构建、签名并安装 r31b，正式界面可用。可通过 Xcode Device Hub 查看屏幕、点击和输入，独立 XCUITest 运行器也可操作已安装的 App。

第 2 步已在 1.1.0 实现并重跑 Linux 验收。

## 正式界面回归（2026-12-13，r31b）

模型、插件和探针测试各用 App 容器内独立的临时数据目录。测试结束后已清理这些目录并移除独立 UI 测试运行器。保留 r31b 并按常规方式启动，默认工作区未显示测试会话，插件页仅有 4 个官方插件。

- 运行状态可打开、关闭，显示会话已保存、Linux 已就绪并绑定默认工作区。通过官方界面完成一轮真实模型对话。重启后再次提示配置 Key，历史问题与完整回复仍可打开。
- 通过工作区选择器新建文件夹后可立即打开。重启后两个工作区都在，当前仍选中新工作区，运行状态显示 Linux 绑定到它。通过 Device Hub 转发按键，简体拼音可以选词并用 Shift+回车在草稿中换行。
- 在 Bash 中运行 Node 和 Git。用 Node 写入文件后，终端回读和工作区文件预览一致。无命令运行时，切到后台 11 秒再返回，草稿、终端输出和文件预览均保留。
- 用未配置 Key 的临时目录[验证 5 个社区插件](../validation/issue23-plugins.md)。`@jonathanleelx/dsh-balance` 启用后重启仍在运行，`@liustack/modsearch` 安装成功并保持停用。两者卸载后，对应依赖、锁文件条目和原生缓存均已清除。`dsh-free-search`、`dsh-cost-meter` 因 Worker 缺少内置模块被拒，`dsh-pet` 因超出解包上限被拒。三者均未留下依赖、锁文件条目或缓存包。
- 内置探针 `cold`、`scheduling`、`execution`、`lifecycle` 通过。一次冷启动从打开项目到 Linux 就绪 10.04 秒，首条命令 992 毫秒，之后 5 条中位数 654 毫秒。探针不计入网页加载时间。双向文件可见性、取消、终端写租约释放和 VM 退出后原生写入均符合预期。并发 3 条命令时 1 条完成、2 条返回 `LEASE_BUSY`。
- `network` 和 `preview` 通过。Linux 内 DNS、GitHub 公开仓库只读查询和 npm 连通。按 [#23 阈值](../validation/issue23-preview-hmr.md)运行 Vite 固定项目，Linux 就绪 10.43 秒、服务器就绪 29.06 秒，合计 39.49 秒，另计 `npm ci` 122.46 秒。5 次热更新均读到新内容，中位数 124 毫秒、最大 321 毫秒。关闭预览后服务仍运行。
- 本机 `make doctor`、`make check` 通过。指定本地依赖后 `make test` 通过 268 项（Swift 184、Node 53、Python 31），跳过可选的联网测试 1 项。单独设 `HARNESS_LIVE_REGISTRY=1` 时，[联网测试](../../runtime/app/test_pnpm.mjs)因要求 `dsh-free-search` 安装成功而失败。另行逐包复测时，测试替身还会误拒 `@liustack/modsearch`。换用构建产物中的 Worker 内置模块清单后，5 个样本的结果均与真机一致。

## 已验证的能力（iPad，r28 及以前）

| 范围 | 结果 | 记录 |
| --- | --- | --- |
| #39 六项前置关口 | 全部通过 | #39 评论、各设计文档 |
| #17 App 竖切：项目、原生工作区、模型回合、shell、终端、会话恢复、Linux 执行生命周期 | 通过，缺口按核对表放行 | [#17 完成条件核对](../validation/issue17-closeout.md)、[测量](../validation/ipad-candidate-measurements.md)、[Linux 执行生命周期](../validation/ipad-linux-execution.md) |
| #18 Git 开发闭环（测试仓库 `lvivvde/harness-acceptance-ts`） | 6 步通过，发现已修 | [#18 验收](../validation/issue18-git-loop.md) |
| #23 预览与 HMR、插件安装、键盘、中文输入法、前后台 | 通过 | [预览与 HMR](../validation/issue23-preview-hmr.md)、[插件](../validation/issue23-plugins.md)、[键盘与前后台](../validation/issue23-keyboard.md) |
| #14 许可证审查 | r28 时只公开源码，已加 MIT `LICENSE`。本版按新授权单独复核 | [简报](../design/license-review-brief.md)、[分发组件](../design/distribution-components.md) |

仍未验证的场景包括独立外接硬件键盘、语音输入法切换、需要 Linux 的社区插件、网页进程被系统结束后的重新加载、断电与系统崩溃。

**下一步** 在另一台设备上用不同开发团队验证安装，补测外接键盘和系统文件提供商完整导入导出。继续调查 XCTest 键盘动画等待和 guest 网络波动。官方插件名输入框仍需防止 iPad 自动纠错和首字母大写。

桥接层以后可评估对尚未派发的 shell 操作重试 `LEASE_BUSY`，保持不重复执行已有副作用的命令。

## 开放任务

| Issue | 说明 |
| --- | --- |
| [#15 路线图](https://github.com/lvivvde/deepseek-harness-ipad/issues/15) | 总入口；#39、#17、#18、#23、#14 已关闭。 |

## 已知缺口与技术约束

- 能力声明的兼容限制：同项目 Linux 命令一次一条（`ONE_COMMAND_AT_A_TIME`），命令运行中进入后台会变成写者未知，需手动释放；`git.write` 只经 shell（`SHELL_ONLY`）。见 [能力声明](../design/capability-declaration.md)。
- shell 工具单条命令 60 s 上限；iPad guest 是单核解释执行，大仓库完整 clone 放不下。
- 9P 共享模式 `none` 不能建 FIFO/socket；iPad 容器大小写不敏感，工作区须显式处理同名。
- libslirp `listen(s,1)` 在 XNU 下积压溢出会 RST。
- 私有 `pthread_fchdir_np` 只做启动检测，符号缺失时 Linux 插件不可用。
- 同 uid 经 /proc、SCM_RIGHTS、写租约 CAS TOCTOU 的隔离缺口保留；shell 能直接 `git commit --no-verify`。
- 每进程 QEMU 最多启动一次；VM 退出后提示关闭并重开 App。
- 物理锁屏与 8 小时验收已取消，不登记通过。

## 文档入口

- 设计：`docs/design/`（调度与隔离、会话恢复、Linux 执行生命周期、能力声明、原生工具、原生只读 Git、模型网关、分发组件）。
- 验收：`docs/validation/`。r28 及以前的记录里写的“候选 App”“`make candidate-*`”就是现在的 App 和 `make` 命令。
- 研究：`docs/research/`，原型代码已删除，见 Git 历史。

## 本机接手资产

全部在忽略的 `build/`，路径相对仓库根。原始证据不可贴聊天、提交或公开。

- `build/device-acceptance/local-settings.json`：私有签名设置（权限 600）；多设备时用 `selected-device-private.json`。
- `build/ipad-check-20261213/` 保存 r31b 的临时签名配置、独立 UI 测试工程、隔离启动脚本和验收证据。设备工具的只读入口未改。
- 清理时注意 `devicectl device copy to --remove-existing-content true` 的作用范围。此次指定 App 的 `tmp` 下单个测试子目录，命令返回错误 7000，复查发现同级的 WebKit GPU 临时目录也消失了。重启后 WebKit 自动重建该目录，网页、工作区与 Linux 状态复验通过。后续避免使用该选项清理共享父目录下的单个子目录。
- `build/test-dependencies/harness/`、`build/worker-dependencies/`：固定官方依赖（`npm ci` 装出）。设置 `HARNESS_TEST_MODULES="$PWD/build/test-dependencies/harness/node_modules"` 后镜像构建测试不跳过。
- `build/guest/` 和 `build/executor/Frameworks` 已切换至 1.1.0 无令牌输入和自建三框架。上一个版本的生成物备份在 `build/r32/before/`。历史镜像留在原处。
- `build/r32/` 包含本轮原始证据、自建执行器、源码缓存和隔离基准。`public-assets/` 是已发布的 10 个文件，`final/unsigned/` 保存未签名包的原始构建，`ipad/signed/` 是从它重签的个人包，后者不可上传。`build/ipad-check-20261213/` 为签名参数、独立 UI 运行器及设备原始证据。`runtime/acceptance/ipad/` 提供不含签名信息的 UI 测试。
- `build/app/`：`Web/`（网页根目录与 `web-receipt.json`）、`app/`、`ipad/`、`ipad-signed-rNN/`（签名构建与收据，r28 前为改名前的构建）、`run/`（macOS 数据根）。
- `build/app/device/`：私有设备脚本。`device-private.py`（install、launch、running、terminate、pull 等，依赖 `scripts/device.py`）、`measure-auto-private.py`（内置探针各阶段）、`stack-private.py`（停住取栈再 detach，不杀进程）及历次证据。脚本按可执行名 `DeepSeekHarness` 找进程；r28 及以前的构建叫 `HarnessCandidateApp`。
- Lima `ubuntu` 内可构建 guest 和跑 Linux 验收，只用隔离盘，不读 iPad 原盘。
- 旧 App 与原型的历史资产：`build/maintenance19/`、`build/prototypes/`、`build/issue39-*`、`build/acceptance-archive/`，可按需清理。

## 持续约束

- 免费开发团队的 App 名额有限。用户已授权按需卸载本项目占位 App（Harness、LinuxPrototype、DeviceAcceptance runner）及后续项目 IPA，不再重复询问；不扩展为其他 App 或无关数据。
- 设备标识、签名身份、凭据和原始日志只留 `build/`；Key 和 token 由用户在设备上输入，不从聊天取值、不替用户输入。不需要模型输出的测试用假 Key。
- API 及 Token 消耗无需另问；外部 Git push 只用用户授权的测试远端。
- 本轮用户允许完成分发核查后将 1.1.0 Beta 1 未签名 IPA 与对应源码一起公开发布。个人签名包永不上传。以后改版重新核对实际分发内容与授权范围，保留历史执行器归档草稿。
- 文档与代码改动走分支和 PR，不直接推 main；每个 PR 合并另获用户同意，用 merge commit。
