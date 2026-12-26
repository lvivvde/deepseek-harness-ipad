# 能力声明：首个兼容范围（#17）

每项能力在任务开始前，都按固定路径执行：

- `native`：在 App 内原生执行，不需要 Linux。
- `linux`：在本项目的 Linux 插件里执行。
- `unsupported`：不提供。

路径一旦确定，就不会改用另一条路径重跑。App 读取 `LinuxPlugin.declaration(project:)` 并显示给用户；下表与代码中的 `CapabilityDeclaration.scope` 一一对应，由 `LinuxPluginTests.testCapabilityDocumentMatchesTheDeclaredScope` 检查。

## 范围

| 能力 | 路径 | 说明 |
| --- | --- | --- |
| `session` | `native` | 官方 Worker 的会话、模型 Agent 与检查点 |
| `fs.read` | `native` | 官方 read 工具，经网关读原生工作区 |
| `fs.write` | `native` | 官方 write 工具；租约期间保存为草稿 |
| `fs.edit` | `native` | 官方 edit 工具；租约期间保存为草稿 |
| `fs.search` | `native` | 官方 glob、grep 工具，按 ripgrep 语义原生实现 |
| `git.read` | `native` | 原生只读 Git 子集，与系统 `git` 差分测试一致；超出子集以退出码 128 拒绝 |
| `review` | `native` | 变更摘要与审阅 |
| `drafts` | `native` | 草稿与冲突的查看、应用和丢弃 |
| `shell` | `linux` | 整段 shell、管道、安装脚本和依赖外部命令的程序 |
| `subprocess` | `linux` | 官方工具派生的子进程 |
| `hook.command` | `linux` | 运行外部命令的 hook |
| `git.write` | `linux` | 一切会修改仓库的 Git 操作，包括 commit、checkout 和 push |
| `workspace.fifo` | `unsupported` | 9P 共享模式 `none` 不能在 Linux 挂载的原生工作区里创建 FIFO |
| `workspace.unix-socket` | `unsupported` | 同上，不能创建 Unix socket |

需要 FIFO 或 Unix socket 的工具，改用 guest 内的私有路径（如 `/tmp`），而不是原生工作区。做不到的，就按上表声明为 `unsupported`。

## 当前是否可用

声明除路径外还带插件状态，以及每一项当前是否可用：

| 插件状态 | 何时 | `linux` 项 |
| --- | --- | --- |
| `NOT_ENABLED` | 项目未启用插件，且 Linux 可用 | 不可用，原因 `LINUX_PLUGIN_NOT_ENABLED` |
| `PREPARING` | 准备中 | 可用，任务等待就绪 |
| `READY` | 就绪 | 可用 |
| `FAILED` | 准备失败或 VM 退出 | 不可用，原因 `LINUX_PREPARE_FAILED` 或 `LINUX_VM_EXITED` |
| `UNAVAILABLE` | 私有符号缺失（无论项目是否启用插件），或 Linux 已绑定到另一个项目 | 不可用，原因 `LINUX_PRIVATE_SYMBOL_MISSING` 或 `LINUX_BOUND_TO_OTHER_PROJECT` |

`native` 项在任何状态下都可用。`unsupported` 项始终不可用，原因 `SHARE_MODE_NONE`。阶段规则见 [linux-plugin-scheduling.md](linux-plugin-scheduling.md)。

## 1.1.0 的入口和限制

原生输入草稿、工作区文件编辑和命令面板的操作说明见 [App 指南](../../ios/HarnessApp/README.md#使用)。输入草稿独立于表中的 `drafts`，后者用于工作区修改。原生命令面板向已绑定工作区的 Linux 提交命令，单条上限为 120 秒。当前源码中，模型的 shell 工具受上游截止时间和取消信号约束，Swift 与 Linux 的共同上限为 600 秒。公开 Beta 1 的 Linux 仍会在 60 秒时截断命令。切换「下次启动」的工作区只影响下一个 App 进程。见[执行与取消验收](../validation/native-startup-ipa.md#linux)和[联网复测](../validation/ipad-network.md)。

## App 的声明

App（#17 时称候选 App）显示的是正式范围加上 App 自己的缺口，由 `AppHost.gapDeclaration` 生成。路径划分不变，不足之处写进声明，不隐藏：

- `git.write`：只有在 shell 中运行的 git 走 Linux。官方 Worker 自己调用的 git（变更审阅）解析到原生只读 Git，超出只读子集以退出码 128 拒绝；官方网页版没有发起仓库写操作的调用方。可用时附原因 `SHELL_ONLY`。
- `hook.command`：项目内的 hook 走 Linux，但官方网页版不加载 hook 插件，没有调用方，只由桥接测试覆盖。可用时附原因 `NO_OFFICIAL_CALLER`。
- `subprocess`：只有 `bash -c` 形式的子进程走 Linux，git 和 rg 走原生。可用时附原因 `BASH_C_ONLY`。
- `shell`：同一项目的 Linux 命令不排队，写租约被占用时其余命令立即被拒（`LEASE_BUSY`），模型并行发出的 shell 调用只有一条运行。可用时附原因 `ONE_COMMAND_AT_A_TIME`。实测见 [iPad 候选 App 的 #17 测量](../validation/ipad-candidate-measurements.md)。
- 另加一项 `terminal`（交互式终端），路径和可用性随 `shell`。可用时附原因 `WRITE_LEASE_WHILE_BUSY`：终端只在有命令运行时持有写租约，期间模型的 shell 命令并入这个租约，原生写入（模型的文件工具、文件面板）照常存为草稿。只支持官方终端面板的 `/bin/bash -i`；非默认 minimal 预设的常驻 bash（`dsh-terminal-bash`）被拒绝（`ARGV_REFUSED`）。规则见 [linux-plugin-scheduling.md](linux-plugin-scheduling.md)。

这些缺口补上后，从候选声明中删去对应条目。

## 收紧与扩展

- #39 关口 3 确认的 4 项收紧见 [native-official-tools.md](native-official-tools.md)。
- 关口 5 的限制见 [git-writes-and-hooks.md](git-writes-and-hooks.md)。

范围的任何变化，都先改 `CapabilityDeclaration.scope` 和本表，并经用户确认。#17 的测量结果只决定范围大小，不改变路径的划分。
