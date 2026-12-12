# #23 插件安装验收

对应 [#23](https://github.com/lvivvde/deepseek-harness-ipad/issues/23) 中的插件能力。10 月的真机验收使用候选 App，12 月使用合并后的 DeepSeek Harness 正式界面。macOS 只算回归证据。另见[预览与 HMR 验收](issue23-preview-hmr.md)和[键盘与前后台验收](issue23-keyboard.md)。

## iPad 正式界面复测（2026-12-13，r31b）

从 `e86c3d1` 构建 App，使用单独的临时数据目录，不配置模型 Key。在「插件 → 添加插件」中选择 npm 官方源，逐个输入下表中的包名和版本。每次操作后核对界面、home 检查点内的依赖与锁文件，以及原生缓存。测试未调用插件查询余额或搜索网页。

| 包与版本 | 真机结果 | 核对结果 |
| --- | --- | --- |
| `@jonathanleelx/dsh-balance@0.1.0` | 安装、启用成功，重启后仍显示 1 个组件运行中 | 1 个锁文件条目、1 个缓存包。卸载后两者及依赖均清除，再次重启仍为空 |
| `@liustack/modsearch@5.10.17` | 安装成功，保持停用 | 连同依赖共 3 个包。卸载后锁文件条目和缓存包均为 0，依赖已清除 |
| `dsh-free-search@1.0.11` | `ERR_PNPM_UNSUPPORTED_PLATFORM` | Worker 缺少 `node:dns`、`node:https` 和 `node:tls` |
| `dsh-cost-meter@1.9.111` | `ERR_PNPM_UNSUPPORTED_PLATFORM` | Worker 缺少 `node:diagnostics_channel` |
| `dsh-pet@0.4.14` | `ERR_PNPM_TOO_LARGE` | 依赖树解包估算为 131 MB，超过 32 MB 上限 |

两个安装成功的样本，其缓存文件名均与锁文件中的 SHA-512 摘要对应。三个被拒绝的样本均未留下对应依赖、锁文件条目或缓存包。英文输入法曾把 `dsh-cost-meter` 的首段自动改为 `Dash` 或 `dish`，安装前已纠正，并在安装详情中复核命令。

### 可选联网测试回归

旧版测试单独开启 `HARNESS_LIVE_REGISTRY=1` 后，[联网测试](../../runtime/app/test_pnpm.mjs)在第二个样本 `dsh-free-search` 处失败。测试要求它和 `dsh-cost-meter` 都返回 `Done`，与上述版本的真机行为不符。原测试没有固定版本，失败后也没有继续执行后续样本。

在本机逐包复测时，原测试替身只识别 4 个 Node 内置模块，额外拒绝了 `@liustack/modsearch`。改用本次构建生成的 Worker 内置模块清单后，5 个包的安装或拒绝结果均与真机一致。该复测只检查安装兼容性，未在本机执行插件代码。

1.1.0 的测试直接读取配套 Worker 中的模块表，固定上表版本，逐项断言成功、拒绝原因及缓存状态。运行 `HARNESS_LIVE_REGISTRY=1 node --test runtime/app/test_pnpm.mjs`，17 项通过，包含全部 5 个联网子测试。

## 方案（用户 2026-10-19 选定“原生 JS 安装”）

官方插件管理器在 profile 目录里调用 pnpm。App 在浏览器 Worker 里提供[虚拟 `pnpm`](../../runtime/app/worker-pnpm.js)，处理官方管理器发出的 `config get registry`、`view`、`add`、`remove` 和 `install`。

- **解析与下载：** 从所选源（默认中国大陆镜像源）解析版本范围，按 sha512 校验每个 tarball，解包到 `/dsh/home/profiles/preview/node_modules`。
- **持久化** 由原生 [`PackageStore`](../../ios/HarnessApp/Sources/Core/PackageStore.swift) 按完整性摘要保存校验过的 tarball。home 检查点包含锁文件 `candidate-lock.json`，排除 `node_modules`。每次 Worker 启动按锁文件重新解包。卸载后，锁文件不再提到的 tarball 会被删除。
- **只装纯 JS：** 以下情况用 pnpm 自己的错误码拒绝，官方界面照常显示原因，并且什么都不改：
  - 有安装脚本（`ERR_PNPM_IGNORED_BUILDS`）；
  - 带原生二进制（`ERR_PNPM_UNSUPPORTED_PLATFORM`）；
  - 入口静态导入了 Worker 没有的 Node 内置模块，例如 `node:https`（`ERR_PNPM_UNSUPPORTED_PLATFORM`，消息写明“`<包> needs node:https`”）。只沿入口的相对静态导入检查，动态 `import()` 和 `require()` 不算；
  - 解包后超过 32 MB（`ERR_PNPM_TOO_LARGE`）；
  - 同一位置需要两个版本（`ERR_PNPM_UNSUPPORTED_TREE`）；
  - git 地址或本地路径（`ERR_PNPM_UNSUPPORTED_SPEC`）。
- **ESM 降级与模块解析：** 插件模块按需降级到 Worker 加载器能执行的形式；`execa`、`events.once` 和 home 内模块解析按 Worker 的能力补齐。
- **卸载锚点：** 官方 web 预览把 `installAnchor` 设成 profile 自己的 `package.json`。管理器认为锚点里列出的包不可卸载，所以任何插件都卸不掉（“卸载失败：这个包不属于当前 profile…”）。`prepare.mjs` 把锚点改为 `/dsh/home/config/candidate-installation.json`（`{"private":true}`）；查找插件目录仍会回落到 profile。

## 历史结果（2026-10）

| 项目 | macOS（2026-10-20） | iPad（r27） |
| --- | --- | --- |
| 官方界面安装 `@jonathanleelx/dsh-balance`，启用 | 通过 | 通过（2026-10-20）：store 有 1 个 tarball，锁文件和 `dependencies` 记录 0.1.0，`bundles` 含该插件 |
| 重启 App 后插件仍在、仍启用 | 通过 | 通过 |
| 官方界面卸载（`dsh-free-search`），store 同步清理 | 通过，store 剩 1 个 tarball | 未测（与 macOS 同一份 Worker 代码） |
| 模型通过插件查询余额（用户在设备上输入真实 Key） | — | 通过（2026-10-21，r28，用户报告，未拉取证据） |
| 安装 `dsh-balance`（无 scope，0.2.7）被官方兼容检查拒绝：同级依赖 `@deepseek-ai/dsh-credentials` 不在 DSH 0.2.0-rc.2 里 | — | 通过，界面显示不兼容原因 |
| 安装 `dsh-free-search` 被拒，界面显示原因，什么都不改 | 通过：`ERR_PNPM_UNSUPPORTED_PLATFORM dsh-free-search needs node:https, which the plugin Worker does not provide` | — |

`make test-candidate`（含 pnpm 11 项，1 项跳过）、`make test-app`（53 项）和 `make check` 通过。

## 限制

- **升级：** 官方界面写明不支持自动更新，要升级就先卸载再装新版。这条路径与上面的卸载、安装相同，没有单独测。
- **需要 Worker 没有的内置模块的插件：** 被拒，例如 `dsh-free-search`（`node:https`）。Worker 里没有 `node:https`，`node:http` 的 `request`/`get` 也不可用。
- **有安装脚本、原生二进制、超过 32 MB 的插件：** 被拒。
- **插件索引入口：** 官方页是静态 `index.html`，点插件索引的条目不会生效，只能手输包名。

## 未验证

- 需要 Linux 的社区插件：还没有找到能装进来的样例，没测。
- 升级：见上面“限制”。
