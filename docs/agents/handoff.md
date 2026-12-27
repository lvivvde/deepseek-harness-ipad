# 开发交接

最后更新于 2026-12-27（北京时间）。本文件记录当前状态、约束和资产入口。任务状态以 GitHub Issues 为准，过往过程见 Git 历史和验收记录。[旧版详细交接](https://github.com/lvivvde/deepseek-harness-ipad/blob/1290821f4f3930748df6dad84555c6e703a80d23/docs/agents/handoff.md)按当时版本保留。

## 开始工作

1. 读根 `CONTEXT.md`、相关 `docs/adr/`，检查 `git status --short`、当前分支和最新提交。保留已有未提交改动。
2. 运行 `gh pr list --state open` 和 `gh issue list --state open`。有与任务相关的待合并分支时先核对该分支。每个 PR 合并单独获用户同意。
3. 真机任务读 [真机自动化](../validation/ipad-device-automation.md)；先用只读 `probe` 确认连接，减少用户交互。
4. 完成后更新本文件的状态、验证和下一步；原始日志、设备、签名参数留在忽略的 `build/`，公开文档只记脱敏结果。

## 当前状态

### 2026-12-27 · 1.1.0 Beta 4

[Beta 4](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.4) 使用标签 `v1.1.0-beta.4`，构建号 5。[PR #79](https://github.com/lvivvde/deepseek-harness-ipad/pull/79) 的合并范围为 `codex/workbench-recovery` 自 Beta 3 以来的启动、键盘、布局、网络、Linux、草稿和工作区改进，以及对应测试与分发材料。下载[同版 IPA、项目源码和校验和](../../runtime/release/README.md#校验安装文件)，重建时使用 448 MiB 系统盘和 31 项工作台适配。

干净回归通过 399 项，默认跳过 2 项联网检查。CI 的原生 Git 差分测试使用发行源码清单里的 Git 2.54.0，详见[复现步骤](../development.md)。网关模拟服务器改为等待监听器关闭，连续 15 轮网关测试均通过。已验证 Mac 和 iPad 构建、未签名包解包、143 个工作台和 Linux 文件、732 条声明及四份依赖归档。详见[发行包核对](../validation/parallel-optimization.md#beta-4-发行包核对)。本次发布未在真机安装构建号 5。原 App、草稿和独立测试版保留，后续优先在 iPad Pro 对照拼音转屏、外接键盘、辅助功能和第二种网络，另测已有数据升级。此前的独立测试版清理授权已用完，不覆盖安装。

### 2026-12-27 · 并行优化和独立真机验证

本地分支 `codex/workbench-recovery` 的独立真机版为 `d73dea3`，未签名包使用 `8235e8d` 的应用源码。两版间的应用改动限于 `WebHost.swift` 和 `SessionRecovery.swift`，包括侧栏触控、横屏阅读、收键后位置和读回内存。[并行优化与真机对照](../validation/parallel-optimization.md)记录分项结果、复现、计时和分发核对。核查时 GitHub 没有开放的 PR 或 Issue。当时尚未推送、合并或发布，公开 Beta 3 对应 `ddb6557`。本地开发包同为 1.1.0 (4)，文件名也相同，请[使用同批文件和工具](../../runtime/release/README.md#本地开发包)。

- 保留原 App 和并排安装的「Harness 测试版」。用户禁止覆盖安装。原 App 有未发送文字，勿启动、结束或检查其工作区。最后一次仅清理独立测试版并全新安装的授权已用完，后续不要沿用。已核对 40 个临时工作区、清理专用样本并移除临时验收运行器。测试版正常重开，原 App 的标识、版本以及应用和数据目录的系统记录均未改变。设备、签名和原始记录仅在本机忽略的 `build/recovery-review-20261226/`。
- 启动优先处理首选项目，其他工作区排队恢复，失败可重试。已保存的选择不会被刚登记的空项目覆盖。三个版本在 iPad 与 Mac 上共测 216 次启动。真机 `d73dea3` 四组重开时，原生输入框出现的中位数为 96 至 100 毫秒，工作台可编辑为 971.5 至 989 毫秒，较同版 Mac 少用 4.2% 至 9.7%。四个项目全部就绪约 5.06 秒，慢于 Mac 的 1.40 秒。此前版本 Linux 冷启动约 10 秒。
- 支持工作区本机备份、导入导出、恢复到新项目，以及保留稿只读预览和导出。处理了目录提交、原项目损坏、同名项目挂载和预览写租约。运行状态分别说明模型、网页和 Linux 连通性，可主动检查公开网页。重建时同时更新官方工作台、原生端和 Linux 运行时，参见[开发说明](../development.md)。
- 修复拼音收键后系统快捷栏上移时工具被挡住的问题。真机逐一实点草稿、找回、文件、命令和状态，均一次打开，工具与系统触控区相隔 4 点。一次连续拼音确认了 10 个汉字，前 9 次收键后都能点回继续输入。转为竖屏约 21 秒后全键盘仍会消失。另有收键后只显示快捷栏、单击未展开的情况。先核对候选和编辑菜单，再点「拼」或键盘图标选「显示键盘」。应用未修改系统键盘设置。
- 工作台侧栏的会话和项目标题现可单击打开或折叠，行尾按钮扩大至 28 点。模拟器覆盖两个项目及同一项目内两条会话的独立草稿。mini 横屏展开键盘时，搜索列表从 22 点增至 94 点，可读历史从 80 点增至约 106 点。另用两种窗口回放了收键后页面残留 189 点偏移的情形。
- `79c0307` 在读会话版本号后及时释放临时对象。Mac 探针读回 8 MiB 内容的两份检查点时，峰值 RSS 中位数从 124.80 降至 89.70 MiB，保存格式不变。与 Beta 3 和前版的互读通过。侧栏、紧凑布局、页面回位和内存优化均未装到实体 iPad。
- Mac 的联合归档对照覆盖了含合并冲突的 Git 项目、未提交修改、未跟踪文件和两份原生冲突草稿。两次独立恢复都保留 70 个相对路径及冲突状态。iPad 真机另测了文件保存重开、本机备份还原、网页和 Linux 中的公开仓库快进拉取。
- 干净构建通过 399 项测试，默认跳过 2 项可选联网测试。`8235e8d` 在 Pro 和 mini 模拟器各通过 27 项。`c641166` 加强了屏幕键盘和草稿的检查，两种尺寸各再通过 3 项。已核对两组日志、Xcode 结果和应用二进制。Mac Release 和本地未签名 IPA 未混入独立测试版入口。配套源码与 IPA 须用同批清单核对，旧工具也可能解开新版包。Mac 部分地址解析为非公网时，原生网页检查仍会拒绝连接。
- 下一步优先在 iPad Pro 对照转屏后全键盘消失、外接键盘、语音切换和 VoiceOver，以及第二种网络下的模型、网页、Git 和断网恢复。文件提供商、低内存设备、现有数据升级仍有限制。iPad 只用独立测试标识，本轮不做覆盖升级。

### 2026-12-26 · Beta 3 后的本地优化（第一阶段）

开发分支 `codex/workbench-recovery` 从 Beta 3 分出。[分项评估、复现和测量](../validation/beta3-review.md)列出本轮证据与后续优先级。截至第一阶段结束尚未推送、合并、改标签或部署到真机。公开版本仍是下方的 1.1.0 (4)。

- iPad 对工作台未发送文字按会话保留本机副本，默认开启，最近 5 条，每条上限 64 KiB。时钟按钮可找回到空白原生草稿，运行状态里可关闭并清空。读取异常时保护原稿，写入前重读，超限时在工作台提示。会话检查点仍不包含这些副本。重建时同时更新工作台与 Swift App。
- 原生工具改用独立底栏，避免拦截工作台输入。停靠全键盘展开时收起底栏，限制长文编辑区高度并抑制旋转后的网页整体上移。Pro 与 mini 模拟器各通过 11 项 UI 用例和额外的已有对话长文输入检查。真机偶发只剩拼音快捷栏的触发条件仍待查。
- 工作区重开时复用无残留临时文件的那次遍历。获取和释放写租约仍各读一次磁盘，不自动解锁。mini 模拟器两版、两种场景共记录 80 次启动。8,193 个文件工作区可用的中位时间从 1,052 降至 682.5 毫秒，工作台可编辑从 1,812.5 降至 1,676.5 毫秒。空项目各项中位数变化在 4 毫秒内。未测本版真机速度。
- 新项目外层仅本人可访问，Linux 共享目录允许只读检查进入，纯原生工作区仍私有。修复 `umask 077` 下新建共享项目挂载失败。已有项目权限未改。按[运行时步骤](../../runtime/README.md#构建-linux)带 `--system-mib 448` 重新生成 guest。只读盘内相同的 Node 头文件改用硬链接。15,247 项磁盘路径核对通过，未删工具。Mac QEMU 实测两种创建掩码下就绪、双向文件、UTF-8、Node、npm、pnpm 和本地 Git 通过。
- 从干净源码运行 `make check-ipad`、`make dependencies`、`make web`、`make test`，通过 323 项，跳过 2 项可选联网测试。另测 5 个 npm 插件样本符合预期。Mac 读取 GitHub 的原生 WebFetch 在混合解析结果下返回 `WEB_BLOCKED_URL`，系统 HTTPS 与 Git 查询各成功 3 次。未使用模型密钥。GitHub 托管检查尚未执行。
- Mac Release 和 iPad 未签名构建通过，本机核对 App 和 Core 源码摘要、Linux 输入、139 个工作台文件、732 条离线声明与 908 项上游输入。临时 IPA 为 185,456,043 字节，沿用构建号 4，仅用于本机内容核查，不得与公开 Beta 3 混用。证据留在忽略的 `build/project-review-20261226/`。
- 第一阶段提出的真机草稿、大项目、拼音、网页读取、Git 拉取和工作区备份等后续工作，进展见 12 月 27 日记录。

### 2026-12-26 · 1.1.0 Beta 3

[公开预发布版](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.3)使用标签 `v1.1.0-beta.3`，App 版本为 1.1.0 (4)。从这次发布的 10 个文件中取同版的未签名 IPA、项目源码和 `SHA256SUMS`，不要与前两版混用。四份依赖源码归档与 Beta 2 相同，来源清单已更新。参见[发行包核对](../validation/issue23-keyboard.md#beta-3-发行包核对)和[分发组件变化](../design/distribution-components.md)。

修复分支 `codex/ipad-keyboard` 从 `9fd9bb1` 开始。真机保留已验证的个人开发包 1.1.0 (3)。构建号 4 的工作台、Linux 文件及 Swift 核心与真机验证版一致，开源页和声明链接指向 Beta 3。Beta 1、Beta 2 标签和资产保持不变。

- 新会话编辑时消除页面二次上移，收起遮挡发送按钮的悬浮工具。13 英寸 iPad Pro 横屏实测，侧栏底部空白约 3 pt，输入框与键盘间距约 32 pt。终端辅助键不再遮住末行，拼音联想、退格、Ctrl+C 中断通过。重建时同时更新工作台、带 `libc-bin` 的 Linux 系统盘、离线声明和 App。
- 真机独立工作区验证网页读取、Git 克隆和拉取。未配置密钥的提示已区分本地缺失和认证失败。本轮不调用付费模型。覆盖安装前后工作区与会话检查点一致，独立测试区已移除。正常启动显示 Linux 就绪。官方网页新会话中未发送的文字这次未自动恢复，已在原界面回填，未发送。原生草稿的保存和恢复单独验证通过。
- Mac 干净构建修复了复制声明前的目录创建顺序。Mac、签名 IPA 和未签名 IPA 的工作台、Linux 输入、声明和源码收据一致。完整回归通过 314 项，跳过 2 项可选联网测试。两种尺寸的模拟器各通过 5 项 UI 用例。真机、签名、测试数据与原始截图只在忽略的 `build/` 中保存。
- 真机有一次保留光标和快捷栏但全键盘消失。点快捷栏「拼」中的「显示键盘」已恢复，随后 10 分钟内 5 次采样均保持展开，触发条件待查。模拟器五次选字后前后台切换正常，未确认的拼音可能被取消。后续检查实体与浮动键盘、语音切换、工作台未发送草稿的跨进程恢复，以及其他网络下 GitHub 连接偶发超时。

### 2026-12-26 · 1.1.0 Beta 2

[公开预发布版](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.2) 使用标签 `v1.1.0-beta.2`，App 版本为 1.1.0 (3)。本次范围为联网修复、运行状态提示、公开未签名包及配套材料。完整性摘要见[发行包核对](../validation/ipad-network.md#beta-2-发行包核对)。本版沿用 Beta 1 的文件名，签名工具、校验和和 IPA 必须取自同一标签。

发布核验涵盖包内文件和个人标识扫描、自签工具的解包检查、731 条离线声明与 908 项上游输入。两版的四个上游源码归档及清单一致。交付后以发布页的 10 个资产和 `SHA256SUMS` 为准。Beta 1 标签和既有执行器归档草稿保持不变。

### Beta 2 真机联网修复（历史）

真机覆盖安装的个人开发包基于当日远端主干 `70aa1fe`，构建号沿用 2。已核对其工作台、Linux 输入和 Swift 核心与 Beta 2 一致。重建此修复需同时更新工作台、Linux 系统盘和原生 App，单独重签 Beta 1 不包含修复。详见[联网复测与排查](../validation/ipad-network.md)。

- 官方 WebFetch 在旧包缺少 Node DNS。已接入 Swift 匿名网页读取，保留官方地址和重定向检查。Linux 命令遵守调用方时限，原生命令面板支持 2 分钟。当前运行正常时，历史中断记录不再触发故障图标。
- 在 iPad 上通过真实对话读取 GitHub 主干和网页标题。隔离工作区的 DNS、Git、npm、浅克隆、超过一分钟的拉取、快进更新 30 个文件和打开 README 均通过。最终包仅再修改状态提示，在默认工作区首次查询遇到 TLS 中断，单次 HTTP/1.1 和随后的默认查询均成功。已核对工作区内容与备份一致。没有待释放的写入锁，未重放旧命令。
- 真机已回到正常启动的工作台，隔离测试目录和运行器已移除。个人 IPA 验签通过，892 个文件与安装输入逐一相同。Mac 版构建、`make doctor`、`make check` 和指定 Harness 依赖的 `make test` 通过，310 项通过，2 项可选联网测试跳过。
- 后续在另一网络复查 GitHub TLS 间歇中断，在能解析出公网地址的 Mac 上重跑可选 WebFetch 测试。本机该项单跑遇到非公网解析结果，按规则拒绝。独立 UI 运行器未启动，跨一分钟用例已通过真机原生命令面板验证。

### Beta 1 发布历史

**1.1.0 (2) 已合入主干。** 2026-12-13，[PR #75](https://github.com/lvivvde/deepseek-harness-ipad/pull/75) 通过合并提交 [`c3a2268`](https://github.com/lvivvde/deepseek-harness-ipad/commit/c3a22687923986cdf8595065968ec503ab6fb326) 进入 `main`，[主干检查](https://github.com/lvivvde/deepseek-harness-ipad/actions/runs/49026110622)通过。公开标签 [v1.1.0-beta.1](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.1) 固定在 `fa1f4c7`，与该合并提交相比仅交接和验收文档有差异。

[文档导航](../README.md) · [自签与重建](../../runtime/release/README.md) · [发布复核](../validation/native-startup-ipa.md) · [应用结构](../../ios/HarnessApp/README.md)

### 任务与下一步

[第一阶段路线图](https://github.com/lvivvde/deepseek-harness-ipad/issues/15)已按完成关闭。8 个直接子项中 7 个完成，[后续维护](https://github.com/lvivvde/deepseek-harness-ipad/issues/37)按原决定取消。另有[六项前置关口](https://github.com/lvivvde/deepseek-harness-ipad/issues/39)通过。2026-12-13 复核了 31 张工单的状态和标签，25 张完成、6 张不再单独推进，没有开放工单。后者包括合并到关口清单的 5 张子任务。

- 优先复测其他开发团队在第二台设备的安装、实体键盘、系统文件提供商导入与导出。另查 XCTest 等待键盘动画超时和 guest HTTPS 波动。
- 语音输入法切换、依赖 Linux 的社区插件、插件原位升级、网页进程意外退出后的重载和突发断电仍未验证。物理锁屏与 8 小时验收已取消。
- 官方插件名输入框可能触发 iPad 自动纠错。可另评估对尚未派发且无副作用的 `LEASE_BUSY` 操作重试，已执行的命令禁止自动重放。

### 文档复核

2026-12-13 更新了安装、构建和[文档导航](../README.md)，修复 10 处指向旧原型或更名前文件的链接。关单核查保留原始范围及未验记录，清理了 8 张已关闭工单上的 9 个待办状态标签。`make doctor`、`make check` 和 305 项本地测试通过，可选联网项未重复运行。本次仅调整文档与署名，不重发 IPA。

### Beta 1 发布版验证

- iPad 先显示原生草稿，Swift 在后台打开工作区，Linux 准备和官方 Worker 启动并行。空白且未交互时自动转入官方页面，可在运行状态内设置默认停留。原生操作包括草稿确认交接与手动恢复、工作区新建和切换、UTF-8 文本编辑和系统「文件」导入导出、命令与取消、下次启动绑定的 Linux 项目、离线许可页。
- 用公开未签名包重签、解包验签、真机覆盖安装。9 次启动中位数为原生输入框挂载 69 ms、工作台编辑器就绪 1,127 ms，同一项目 Mac 版为 1,274 ms。冷启动 Linux 约 9.8 秒。Vite 预览、5 次 HMR、双向文件可见、终端、取消、故障后原生写入、DNS、Git 和 npm 通过。独立 HTTPS 探针偶有超时，重复键盘自动化也有 XCTest 等待动画超时，详见验收。
- 系统盘已从 1,024 MiB 减到 512 MiB，移除重复 Harness。`initramfs.gz` 构建时展开为 cpio，每次运行私下追加临时 token。自建 QEMU、GLib 和 libslirp 取代旧 UTM SE 预编译闭包。参见[分发组件](../design/distribution-components.md)。
- 默认构建命令、`make doctor`、`make check` 和指定依赖的 `make test` 通过（305 项，另跳过 1 项可选联网测试）。固定插件版本、读取真实 Worker 模块表后，单独运行联网测试 17 项通过。
- GitHub 发布页与安装指南可匿名访问。已对照 10 个资产的名称、大小和 SHA-256，匿名下载并逐字节核对三个安装文件，另在独立目录重建 IPA。原有执行器归档草稿未修改。
- iPad 已清理本轮隔离测试目录，装回正式重签包并正常启动，独立测试运行器已移除。个人 IPA 内 892 个文件与装机目录逐一相同。
- 1.1.0 验收没有再次调用计费模型。真实对话与插件安装卸载证据见下方 r31b 记录。

## 架构与合并历史

当前只维护 **DeepSeek Harness**。仓库默认 Bundle ID 为 `org.lvivvde.harness.candidate`，已有安装升级时沿用自己的团队和标识。架构见 [ADR 0003](../adr/0003-native-worker-with-project-linux.md)：官方 Worker 在 WKWebView 中运行，Swift 是唯一权威，Linux 是项目级插件，在 App 进程内的 QEMU 里运行。结构和签名见 [App 说明](../../ios/HarnessApp/README.md)，构建输入见 [runtime/README.md](../../runtime/README.md)。

[单一 App 方案](../design/single-app-plan.md)第 1 步（[PR #72](https://github.com/lvivvde/deepseek-harness-ipad/pull/72)）已合并：删掉旧正式 App、研究 App 和原型，纯改名为 `HarnessCore`、`runtime/app`、`build/app`，版本 1.0.0。落盘或设备上的名字不改：bundle ID、`candidate-lock.json`、`config/candidate-installation.json`、`HARNESS_CANDIDATE_*` 启动环境变量、Worker 帧和挂接点的 `candidate*` 标识、guest 里的 `.plan500-identity` 和 `/run/plan500*`。当时的 `make` 目标包括 `doctor`、`check`、`test`、`web`、`app`、`ipad`；设备工具只剩只读 `scripts/device.py probe`。

[PR #73](https://github.com/lvivvde/deepseek-harness-ipad/pull/73) 于 2026-10-21 合入官方工作台。以下是原生草稿入口加入之前的状态。

- 整窗就是官方网页界面（左侧栏新会话、插件、工作区列表；输入框带模型选择和“工作区内修改”）。自建的 SwiftUI 侧栏删掉，运行状态（会话保存、Linux、预览、能力声明）挪到右下角小圆按钮的表单里，macOS 菜单“运行状态…”（⌘⇧I）。界面文字中文。
- 第一次启动自动建“默认工作区”（启用 Linux），启动时打开全部项目再显示网页。
- 官方工作区选择器的浏览后端被包装：根是 `/dsh/workspace`，列出原生项目；“新建文件夹”就新建一个原生项目（启用 Linux）。`registry.resolveByPath` 对还没打开的项目返回 undefined，否则官方会报 `ENOENT: no open project, realpath`。
- 官方首次提示和“设置 → 模型”写 Key 时经 `credentials.set` 交给 Swift（`model-key`），Worker 只留占位值，见 ADR 0003。
- 官方侧栏在页面宽度小于 1024 px 时收成图标条；macOS 窗口被遮挡时 CSS 动画暂停，后台截图里侧栏文字是空的，前置窗口就正常，不是缺陷。
- macOS 上 `make app` 通过，桥接测试 23/23。前置窗口可见完整侧栏，能自动建默认工作区。选择器可列出项目，新建文件夹后可立即打开，重启后项目都在。运行状态表单正常，Linux 绑定到项目。此前 macOS 验收中，Key 输入只由单元测试覆盖。
- r31b 使用 `e86c3d1` 构建、签名并安装，正式界面可用。可通过 Xcode Device Hub 查看屏幕、点击和输入，独立 XCUITest 运行器也可操作已安装的 App。

1.1.0 完成第 2 步，系统盘精简与原生交互的结果见[发布版验收](../validation/native-startup-ipa.md)。

## 正式界面回归（2026-12-13，r31b）

模型、插件和探针测试各用 App 容器内独立的临时数据目录。测试结束后已清理这些目录并移除独立 UI 测试运行器。当时对 r31b 做常规启动复核，默认工作区未显示测试会话，插件页仅有 4 个官方插件。

- 运行状态可打开、关闭，显示会话已保存、Linux 已就绪并绑定默认工作区。通过官方界面完成一轮真实模型对话。重启后再次提示配置 Key，历史问题与完整回复仍可打开。
- 通过工作区选择器新建文件夹后可立即打开。重启后两个工作区都在，当前仍选中新工作区，运行状态显示 Linux 绑定到它。通过 Device Hub 转发按键，简体拼音可以选词并用 Shift+回车在草稿中换行。
- 在 Bash 中运行 Node 和 Git。用 Node 写入文件后，终端回读和工作区文件预览一致。无命令运行时，切到后台 11 秒再返回，草稿、终端输出和文件预览均保留。
- 用未配置 Key 的临时目录[验证 5 个社区插件](../validation/issue23-plugins.md)。`@jonathanleelx/dsh-balance` 启用后重启仍在运行，`@liustack/modsearch` 安装成功并保持停用。两者卸载后，对应依赖、锁文件条目和原生缓存均已清除。`dsh-free-search`、`dsh-cost-meter` 因 Worker 缺少内置模块被拒，`dsh-pet` 因超出解包上限被拒。三者均未留下依赖、锁文件条目或缓存包。
- 内置探针 `cold`、`scheduling`、`execution`、`lifecycle` 通过。一次冷启动从打开项目到 Linux 就绪 10.04 秒，首条命令 992 毫秒，之后 5 条中位数 654 毫秒。探针不计入网页加载时间。双向文件可见性、取消、终端写租约释放和 VM 退出后原生写入均符合预期。并发 3 条命令时 1 条完成、2 条返回 `LEASE_BUSY`。
- `network` 和 `preview` 通过。Linux 内 DNS、GitHub 公开仓库只读查询和 npm 连通。按 [#23 阈值](../validation/issue23-preview-hmr.md)运行 Vite 固定项目，Linux 就绪 10.43 秒、服务器就绪 29.06 秒，合计 39.49 秒，另计 `npm ci` 122.46 秒。5 次热更新均读到新内容，中位数 124 毫秒、最大 321 毫秒。关闭预览后服务仍运行。
- 本机 `make doctor`、`make check` 通过。指定本地依赖后 `make test` 通过 268 项（Swift 184、Node 53、Python 31），跳过可选的联网测试 1 项。单独设 `HARNESS_LIVE_REGISTRY=1` 时，[联网测试](../../runtime/app/test_pnpm.mjs)因要求 `dsh-free-search` 安装成功而失败。另行逐包复测时，测试替身还会误拒 `@liustack/modsearch`。换用构建产物中的 Worker 内置模块清单后，5 个样本的结果均与真机一致。该测试已在 1.1.0 修正，见[联网测试回归](../validation/issue23-plugins.md#可选联网测试回归)。

## 已验证的能力（iPad，r28 及以前）

| 范围 | 结果 | 记录 |
| --- | --- | --- |
| #39 六项前置关口 | 全部通过 | #39 评论、各设计文档 |
| #17 App 竖切：项目、原生工作区、模型回合、shell、终端、会话恢复、Linux 执行生命周期 | 通过，缺口按核对表放行 | [#17 完成条件核对](../validation/issue17-closeout.md)、[测量](../validation/ipad-candidate-measurements.md)、[Linux 执行生命周期](../validation/ipad-linux-execution.md) |
| #18 Git 开发闭环（测试仓库 `lvivvde/harness-acceptance-ts`） | 6 步通过，发现已修 | [#18 验收](../validation/issue18-git-loop.md) |
| #23 预览与 HMR、插件安装、键盘、中文输入法、前后台 | 通过 | [预览与 HMR](../validation/issue23-preview-hmr.md)、[插件](../validation/issue23-plugins.md)、[键盘与前后台](../validation/issue23-keyboard.md) |
| #14 许可证审查 | r28 时只公开源码，已加 MIT `LICENSE`。本版按新授权单独复核 | [简报](../design/license-review-brief.md)、[分发组件](../design/distribution-components.md) |

## 已知缺口与技术约束

- 能力声明的兼容限制：同项目 Linux 命令一次一条（`ONE_COMMAND_AT_A_TIME`），命令运行中进入后台会变成写者未知，需手动释放；`git.write` 只经 shell（`SHELL_ONLY`）。见 [能力声明](../design/capability-declaration.md)。
- 当前源码中，原生「运行命令」面板单条上限为 120 秒，模型 shell 遵守调用方给出的时限，最长 600 秒。旧版 Linux 在 60 秒处提前终止命令。iPad guest 采用单核解释执行，大型仓库克隆时间和空间需单独评估。
- 9P 共享模式 `none` 不能建 FIFO/socket；iPad 容器大小写不敏感，工作区须显式处理同名。
- libslirp `listen(s,1)` 在 XNU 下积压溢出会 RST。
- 私有 `pthread_fchdir_np` 只做启动检测，符号缺失时 Linux 插件不可用。
- 同 uid 经 /proc、SCM_RIGHTS、写租约 CAS TOCTOU 的隔离缺口保留；shell 能直接 `git commit --no-verify`。
- 每进程 QEMU 最多启动一次；VM 退出后提示关闭并重开 App。

## 文档入口

- 设计：`docs/design/`（调度与隔离、会话恢复、Linux 执行生命周期、能力声明、原生工具、原生只读 Git、模型网关、分发组件）。
- 验收：`docs/validation/`。r28 及以前的记录里写的“候选 App”“`make candidate-*`”就是现在的 App 和 `make` 命令。
- 研究：`docs/research/`，原型代码已删除，见 Git 历史。

## 本机接手资产

全部在忽略的 `build/`，路径相对仓库根。原始证据不可贴聊天、提交或公开。

- `build/beta4-20261227/` 为 Beta 4 构建、核验和发布目录。只有 `distribution/` 下的 10 份发布文件可用于该版本发布，签名输入、构建收据和原始日志留在本机。
- `build/beta3-20261226/` 和 `build/beta2-20261226/` 分别留存 Beta 3 和 Beta 2 发布核查。仅 `distribution/` 内清单列出的 10 个文件用于 GitHub 发布。
- `build/ipad-network-20261226/` 留存本次联网复测和工作区备份，`signed2/` 是最终装机包。重建工作台和 guest 前的输入在 `before/`。此目录仅限本机使用。
- `build/device-acceptance/local-settings.json`：私有签名设置（权限 600）；多设备时用 `selected-device-private.json`。
- 清理时注意 `devicectl device copy to --remove-existing-content true` 的作用范围。此次指定 App 的 `tmp` 下单个测试子目录，命令返回错误 7000，复查发现同级的 WebKit GPU 临时目录也消失了。重启后 WebKit 自动重建该目录，网页、工作区与 Linux 状态复验通过。后续避免使用该选项清理共享父目录下的单个子目录。
- `build/test-dependencies/harness/`、`build/worker-dependencies/`：固定官方依赖（`npm ci` 装出）。设置 `HARNESS_TEST_MODULES="$PWD/build/test-dependencies/harness/node_modules"` 后镜像构建测试不跳过。
- `build/guest/` 和 `build/executor/Frameworks` 已切换至 1.1.0 无令牌输入和自建三框架。上一个版本的生成物备份在 `build/r32/before/`。历史镜像留在原处。
- `build/r32/` 包含本轮原始证据、自建执行器、源码缓存和隔离基准。`public-assets/` 是已发布的 10 个文件，`final/unsigned/` 保存未签名包的原始构建，`ipad/signed/` 是从它重签的个人包，后者不可上传。`build/ipad-check-20261213/` 留存 r31b 和 1.1.0 的私有签名参数、独立 UI 运行器、隔离启动脚本及原始证据。`runtime/acceptance/ipad/` 提供不含签名信息的 UI 测试。
- `build/app/`：`Web/`（网页根目录与 `web-receipt.json`）、`app/`、`ipad/`、`ipad-signed-rNN/`（签名构建与收据，r28 前为改名前的构建）、`run/`（macOS 数据根）。
- `build/app/device/`：私有设备脚本。`device-private.py`（install、launch、running、terminate、pull 等，依赖 `scripts/device.py`）、`measure-auto-private.py`（内置探针各阶段）、`stack-private.py`（停住取栈再 detach，不杀进程）及历次证据。脚本按可执行名 `DeepSeekHarness` 找进程；r28 及以前的构建叫 `HarnessCandidateApp`。
- Lima `ubuntu` 内可构建 guest 和跑 Linux 验收，只用隔离盘，不读 iPad 原盘。
- 旧 App 与原型的历史资产：`build/maintenance19/`、`build/prototypes/`、`build/issue39-*`、`build/acceptance-archive/`，可按需清理。

## 持续约束

- 按 [AGENTS.md](../../AGENTS.md) 保留贡献者主作者身份。本机仅在仓库级别配置了 `mailmap.file`。用 `git shortlog -sn --group=trailer:co-authored-by main` 查看共同署名汇总。原始提交和发布标签保持不变。
- 免费开发团队的 App 名额有限。用户已授权按需卸载本项目占位 App（Harness、LinuxPrototype、DeviceAcceptance runner）及后续项目 IPA，不再重复询问；不扩展为其他 App 或无关数据。
- 设备标识、签名身份、凭据和原始日志只留 `build/`；Key 和 token 由用户在设备上输入，不从聊天取值、不替用户输入。不需要模型输出的测试用假 Key。
- API 及 Token 消耗无需另问；外部 Git push 只用用户授权的测试远端。
- 1.1.0 Beta 1 至 Beta 4 的公开范围为未签名 IPA 与对应源码、声明、安装和重建说明、校验和。个人签名包永不上传。以后改版重新核对实际分发内容与授权范围，保留历史执行器归档草稿。
- 文档与代码改动走分支和 PR，不直接推 main；每个 PR 合并另获用户同意，用 merge commit。
