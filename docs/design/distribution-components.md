# 分发组件清单

## Beta 4 分发变化

[Beta 4 发布文件](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.4)对应 1.1.0 (5)。已核对工作台的 318 个 VFS 包、732 条离线声明和 908 项上游源码输入。四份依赖源码归档和 `sources.json` 与 Beta 3 逐字节相同。项目源码、未签名 IPA、声明、重建说明和摘要随本版更新。详见[发行包核对](../validation/parallel-optimization.md#beta-4-发行包核对)。

工作台的[有序清单](../../runtime/app/web-adaptations.json)从 Beta 3 的 28 项增至 31 项，增加的 3 项都作用于已有上游包的构建副本。

| 适配 | 上游包 | Beta 4 行为 |
| --- | --- | --- |
| `workbench-draft-mirror` | `@deepseek-ai/dsh-client-ui-conversation` | 在官方编辑器的纯文本回调中，把文本和会话标识交给已启用草稿恢复的 iPad 宿主。保留官方保存逻辑。 |
| `native-client-script-utf8` | `@deepseek-ai/dsh-client-modules` | 用 `TextDecoder` 和 `TextEncoder` 处理批量脚本，保留开头的 BOM、脚本顺序及调试路径。无效 UTF-8 沿用原来的 Buffer 解码。 |
| `workspace-startup-selection` | `@deepseek-ai/dsh-client-ui-workspace` | 优先保留工作台已保存的选择。没有选择时优先从有会话的项目中选取，避免刚在后台登记的空项目抢占启动位置。 |

维护时同时更新[打包脚本](../../runtime/app/prepare.mjs)、适配清单与对应测试。`make web` 将清单写入 `web-receipt.json` 的 `adaptations`。构建、审计和重签都核对清单内容与顺序，另核对网页文件集合及 SHA-256。复核公开包要使用对应发布标签的工具。

按[当前构建参数](../../runtime/README.md#构建-linux)，只读系统盘为 448 MiB。只有 `/opt/node/include/` 中权限与内容相同的 `.h` 文件共用硬链接。保留 2,808 条头文件路径，改变了 inode 和链接数。系统盘保持每 16 KiB 一个 inode 的密度，用户盘种子沿用原参数。没有删减 Linux 软件包、证书、语言环境或上游声明。最初的精简对照见[分项评估](../validation/beta3-review.md)。

随后修正只读服务对 Node 和 pnpm 的访问。构建脚本为归档中未单列的父目录显式设置 `0755`，保留归档已有的权限。分别在 `umask 022` 和 `077` 下重建后，核对的是路径、内容和权限。ext4 的 UUID、时间戳和物理布局可能不同，核查每份成品时仍要使用该次构建的收据。

## 1.1.0 Beta 3（2026-12-26）

工作台仍有 318 个 VFS 包，适配增至 28 项。新增 `model-key-hint`，在打包的聊天和轨迹视图中区分本地缺少 API Key 与认证失败。只保留固定的缺失标记，继续移除服务提供方的认证错误正文。

Linux 增加同一 Debian 快照的 `libc-bin`，为交互终端提供 C.UTF-8 字符数据。共 136 个 Debian 二进制包，仍对应 92 个源码包，新包复用现有 glibc 源码。[Beta 3 发布文件](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.3)对应 1.1.0 (4)，包含 732 条离线声明。已核对 140 项 guest 输入和 908 项上游源码输入。四份上游源码归档与 Beta 2 逐字节相同，`sources.json` 增补了三个 glibc 源文件与 `libc-bin` 的对应关系。项目源码、声明、安装说明和摘要随本版更新。详见[发行包核对](../validation/issue23-keyboard.md#beta-3-发行包核对)。

## 1.1.0 Beta 2（2026-12-26）

[Beta 2 发布文件](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.2)的构建号为 3。项目源码包含本次 Swift、Worker 与 Linux 命令时限修复。重新导出的四份上游源码归档及 `sources.json` 与 Beta 1 相同。731 条声明中只有本项目的源码下载链接更新。见[发行包核对](../validation/ipad-network.md#beta-2-发行包核对)。

工作台收据增加第 27 项适配 `native-web-fetch`。`runtime/app/prepare.mjs` 在打包副本中把官方 `@deepseek-ai/dsh-web-fetch-http` 的解析与单次 GET 接到 Swift。上游继续负责公网地址判定、同源重定向、文本解码与大小限制。Swift 通过系统 Network、Security 和 CFNetwork 框架连接已检查的数值地址，不携带模型密钥或浏览器 Cookie。没有增加 npm 包或随包分发的网络库。Linux 的命令超时修正需要重建 guest。已发布的 Beta 1 文件不变。

## 1.1.0 Beta 1（2026-12-13）

[发布文件](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.1)包含未签名 IPA、项目源码、四份上游源码 tar、逐文件来源与摘要、重建说明、声明全文和 SHA-256。可按[Beta 1 安装和重建指南](https://github.com/lvivvde/deepseek-harness-ipad/blob/v1.1.0-beta.1/runtime/release/README.md)自行修改、替换库和重新签名。下文旧表作为历史记录保留。

| 层 | 本版实际分发内容 | 核查 |
| --- | --- | --- |
| 原生 | 自有 Swift、SwiftUI 和 UIKit 代码，采用 MIT。移植的 Git 脚本保留 GPLv2、LibXDiff 保留 LGPL-2.1-or-later。`native-git-objects.js` 是项目自有的对象格式实现 | 项目归档保留脚本与文件头。另附 Git 2.54.0 源码 |
| 工作台 | [上游 Harness](https://github.com/deepseek-ai/deepseek-harness/tree/639ed015397290b3745d163aafe02ffee4aa3f84) 0.2.0-rc.2，官方 MIT。实际 VFS 为 318 个包、2,057 个文件 | `Web/web-receipt.json` 列出 26 项适配。相对 r28 增加延迟语法高亮、直接加载脚本 Blob、原生草稿交接、稳定的调试路径 |
| 进程内执行器 | 自建 QEMU 10.0.12-utm（GPLv2）、GLib 2.83.0（LGPL-2.1+）、libslirp 4.9.1（BSD）。另含 PCRE2、proxy-libintl、libucontext、libfdt | 检查 arm64 iOS Mach-O 和动态导入。除系统库仅有上述三个框架，无 SPICE、Vulkan、预编译 OpenSSL 或其他 UTM App 组件。组合可执行程序按 GPLv2 分发 |
| Linux | Alpine 6.18.52-0-virt 与模块、Debian 13 arm64、Node 24.21.0、pnpm 11.28.4、BusyBox 和本项目 agent，独立 guest | 与签名 Debian 索引核对 135 个二进制包到 92 个源码包的映射。附内核补丁和配置、Node 源码、pnpm 发布包。没有旧 Harness 树、静态通信凭据或用户盘 |

实际依赖与保守补充项由 `runtime/release/dependencies.py` 列出。`sources.json` 包含 908 项锁定输入，`Notices/index.json` 包含 731 条离线声明。Worker 构建链与部分前端内嵌依赖使用额外的归档覆盖，前端预打包产物仍按官方发布包逐字节锁定。ExcelJS 浏览器包中的间接依赖按内嵌源码映射补充，部分经构建工具改写的文件无法唯一反推上游的发布版本，因此补充表不作为每一行代码的唯一版本证明。有关代码和许可文本均保存在可检查的上游归档内。

主要许可参考 [QEMU 许可证](https://www.qemu.org/docs/master/about/license.html)、[GPLv2](https://www.qemu.org/license-gpl-2/)、[LGPL-2.1](https://spdx.org/licenses/LGPL-2.1-or-later.html)、[GPLv3](https://spdx.org/licenses/GPL-3.0-only.html) 和 [Harness LICENSE](https://github.com/deepseek-ai/deepseek-harness/blob/639ed015397290b3745d163aafe02ffee4aa3f84/LICENSE)。`runtime/release/notices.py` 保留上游许可正文、声明、执行器中附加的宽松许可文件头和 Debian 的 copyright / common-licenses。工程核查范围见[简报](license-review-brief.md)。

## 历史清单（给 #14 的材料）

**状态：已按 iPad 候选构建收据核对（2026-10-21，r28）。** 本文列出候选 App 随 IPA 分发的组件。核对用的是当前装在用户 iPad 上的签名构建 r28（与 main `7eb19c1` 的源码一致；之后的 main 只改了文档）。上一次核对是 2026-10-11 的 r9。iPad `.app` 约 1.1 GB：Linux 输入约 1.0 GB，执行器约 100 MB。给法律判断用的问题见 [许可证审查简报](license-review-brief.md)。

> 2026-10-21 起候选 App 是唯一的 App，改名为 DeepSeek Harness，旧 App 和研究原型已退役（[方案](single-app-plan.md)）。本文的路径和模块名已随改名更新；组件内容与 r28 相同。

- 组件集合与各文件 SHA256 以 iPad 构建收据（`build-safe.json` 的 `inputs`、`web`、`executor` 字段）为准。`executor` 记的是核对过的源闭包，即构建脚本剥离旧签名、重新签名之前的文件，所以与安装包内的二进制摘要不同。收据只留在忽略的 `build/`，公开时只记脱敏结果。
- r28 收据与本表一致：22 个 framework（第 4 节），3 个 guest 输入（第 5 节），网页根目录 139 个文件，其中有 4 个原生 Git 脚本（第 2 节）、318 个 npm 包（第 3 节），以及 22 项适配。
- 自 r9 以来的变化：
  - 适配从 12 项增加到 22 项：插件安装 9 项和终端辅助键 1 项（第 3 节第 9、10 条）。
  - 新增 Swift 文件 `PackageStore.swift` 和 `CandidateKeyRow.swift`（现名 `TerminalKeyRow.swift`）（第 1 节）。
  - guest agent 加了开发服务器转发和 Git 配置隔离，因此 initramfs 的摘要变了（第 5 节）。
  - 执行器、`Image`、`system.raw` 和两个锁文件都没变。
- 许可证结论属于 #14，不在 #17 范围内。本表只记来源和链接方式；已知的许可证事实只是供 #14 核对的线索，不是判断。

## 1. App 自有 Swift 代码

全部来自本仓库的 `ios/HarnessApp`（Swift Package `HarnessRuntime`），静态链接进 App 可执行文件。

| 模块 | 内容 |
| --- | --- |
| `HarnessHost` | 项目网关、Linux 启动器与就绪证明 |
| `NativeWorkspace` | 原生工作区耐久层 |
| `LinuxPlugin` | 私有接口检测、阶段与能力声明 |
| `ModelGateway` | 模型请求的增量流式网关 |
| `NativeTools` | 原生文件、搜索和图片工具，以及原生 Git 宿主 |
| `HarnessCore` | App 的原生权威 `AppHost`、项目登记、VM 接口（iPad 上为进程内 `EmbeddedMachine`）、插件 tarball 存储 `PackageStore` 与测量探针 |

App 外壳在 `ios/HarnessApp/App/Sources`，包括 SwiftUI 界面、WKWebView 宿主、回环资源服务和终端辅助键排。工程由 `runtime/app/build.py` 生成。

仓库根目录的 `LICENSE` 为 MIT（2026-10-21 添加），文件头另有声明的文件除外，见[简报](license-review-brief.md)问题 6 和审查结果。

## 2. 原生只读 Git（新增）

这些 JS 模块在 `NativeGitHost` 的私有 JSContext 中运行，随 App 资源分发。它们是 git v2.54.0 的移植，文件头自带版权与许可证声明：

| 文件 | 来源 | 文件头声明 |
| --- | --- | --- |
| `native-git.js` | 派生自 git | GPLv2 |
| `native-git-match.js` | git 的 `wildmatch.c`、`dir.c`、`attr.c`、`quote.c` | GPLv2 |
| `native-git-xdiff.js` | git 自带的 LibXDiff（`xdiffi.c`、`xprepare.c`、`xutils.c`） | LGPL-2.1-or-later（LibXDiff，Davide Libenzi） |
| `native-git-objects.js` | 按 git v2.54.0 的对象和 pack 格式自写 | 文件头没有许可证声明，只说明按 git 的格式读写（2026-10-21 核对） |

文件位于 `runtime/native-git/`。App 的网页根目录由 `runtime/app/prepare.mjs` 从这里复制，并按哈希收据核对。选型理由见 [native-read-only-git.md](native-read-only-git.md)。

## 3. 官方 Worker 及适配

| 组件 | 版本 | 说明 |
| --- | --- | --- |
| `@deepseek-ai/dsh-experimental-webworker-runtime` | `0.2.0-rc.2` | 官方 Worker 运行时，在 WKWebView 中运行 |
| `@deepseek-ai/dsh-experimental-webworker-packer` | `0.2.0-rc.2` | 构建期组装 web profile，本身不分发 |
| Zod | `4.6.5` | 改用其发布的 CJS 等价物 |
| 依赖树 | 见两个锁文件 | 见下文 |

App 网页根目录的内容来自两棵依赖树：

- `runtime/harness-package-lock.json`（SHA256 `1a60fdd7…`，与收据 `harnessLockSha256` 一致）是固定的官方 `@deepseek-ai/dsh@0.2.0-rc.2` 树。Worker 的 VFS 镜像 `vfs-image.tar.gz` 和官方前端 `dsh-web-frontend/dist` 都来自这棵树。镜像中有 318 个 npm 包，其中 250 个是 `@deepseek-ai/*`。各包 `package.json` 里的 `license` 字段：MIT 300 个；Apache-2.0 10 个（`@opentelemetry/*`）；ISC 3 个（`picocolors`、`semver`、`yaml`）；BSD-3-Clause 3 个（`@deepseek-ai/node-addon-system`、`diff`、`fast-uri`）；BSD-2-Clause 1 个（`@mixmark-io/domino`）；Python-2.0 1 个（`argparse`）。这些只是包自己声明的字段，没有逐个核对 LICENSE 文件。前端 `dist` 是打包好的产物，里面打进的第三方代码和字体（如 KaTeX）不按包列出。
- `runtime/worker-dependencies/package-lock.json` 提供 `dsh-experimental-webworker-runtime`（`worker.js`、`client.js`）、`dsh-client-web`（`apply-injections.js`）和构建期的打包器。这三个包都是 `0.2.0-rc.2`，声明 MIT。

同一棵官方树的 Node 版本还装在 `system.raw` 的 `/opt/harness` 中，见第 5 节。

适配逐项公开，全部实现在 `runtime/app/prepare.mjs`：

1. **Zod CJS**：ESM 导出选择 Zod 发布的 CJS 等价物，避开模块 lowering 后循环引用的 TDZ。
2. **原生构造器比较**：把 `dsh-tools` 和 `dsh-cordis-host-runner` 中精确匹配 Chromium 原生函数字符串的检查，改为比较当前 realm 的原生 `Object`/`Array`。
3. **WebKit disposal**：补齐缺失的 `Symbol.dispose` 和 `Symbol.asyncDispose`。

研究阶段的诊断和调试仪器不进入 App。

4. **Worker 挂接点**（`prepare.mjs`）：在官方 Worker 的副本中加三处挂接，每处锚点必须恰好出现一次。分别用于恢复 Worker home、装入 Worker 桥接，以及让 `node:fs/promises` 先走桥接路由。已安装的官方包不修改。
5. **Worker 补充**（`prepare.mjs`）：
   - 补上 Worker 没有的 `fs/promises.copyFile`，供快照插件复制 VFS 字节。
   - 在 Worker 开头过滤 App 自己的消息帧，避免官方隧道因未知帧失败。
6. **VFS 镜像入口**（`prepare.mjs`）：官方终端控制器经 `createLazyRequire` 加载 `@xterm/headless`、`@xterm/addon-serialize`，打包器的清扫看不到。所以打包入口在打包器自己的种子之外加上这两个包，镜像随之带上 `@xterm/headless` 6.0.0 和 `@xterm/addon-serialize` 0.14.0。打包器的种子未导出，构建时核对其副本与 `prepare.mjs` 里的一致，并核对两个包的主文件在镜像内。
7. **官方页面**（`prepare.mjs`）：在官方 `index.html` 中加 importmap 和 `connector.js`，让传输层先于入口建立。
8. **Worker 桥接**（`worker-bridge.js`、`session-recovery.js`、`connector.js`）：
   - 项目内的文件、搜索、只读 Git、图片编解码和模型请求走原生网关。
   - 项目内的 shell 命令走 Linux。官方 bash 工具在项目内跳过 Worker 的虚拟沙箱启动器，因为 VM 本身就是隔离；结果里的 `sandbox.denied` 固定为 `false`。
   - 命令在 guest 中以 `/bin/sh -c` 运行；`system.raw` 里的 `/bin/sh` 指向 bash，所以实际是 bash 的 POSIX 模式。
   - 项目内的交互式终端在 guest 的 pty 上运行 `/bin/bash -i`，输出经长轮询读回，交给官方终端控制器。只接受 `/bin/bash -i`。

   - 会话恢复 module 等官方 flush 后采集 home，并等待原生耐久确认；新增保存帧用于手动重试和前后台保存尝试。恢复受阻时不启动官方树。
9. **插件安装**（`worker-pnpm.js`、`prepare.mjs`，#23）：Worker 里的虚拟 `pnpm` 回答官方插件管理器；补上 `execa`、`events.once`、home 内模块解析和插件元数据解析；插件模块按需降级；卸载锚点改到 `config/candidate-installation.json`；入口静态导入 Worker 没有的内置模块时拒绝安装。官方 web 预览保留 profile 自己的 `package.json`。
   - 插件是用户在 App 里自己从 npm 源下载的，不随 IPA 分发；IPA 里只有安装器。
10. **终端辅助键**（`prepare.mjs` 的 `patchTerminalClient`，#23）：在 `dsh-client-ui-sidebar-terminal` 的副本里给终端窗格加一个输入入口，原生辅助键排经它写入。

网页收据 `web-receipt.json` 的 `adaptations` 字段逐项列出上述改动。

## 4. Linux 执行器（插件）

执行器是 UTM SE 构建的 QEMU 10.0.12 iOS framework 闭包，共 22 个 framework，随 IPA 的 `Frameworks/` 分发，由 App 进程载入。App 构建按 `build/executor/frameworks.json`（`runtime/prepare-executor.py` 生成）核对集合和 SHA256，嵌入时去掉原签名和调试符号后用 App 的身份重签；QEMU 数据目录（`-L`）为空的 `qemu/`。逐个 framework 的上游、版本和链接图见 [runtime-licensing.md](../research/runtime-licensing.md) 第 1 节。

[runtime-licensing.md](../research/runtime-licensing.md) 中的风险 R1（OpenSSL 与 Vulkan-Loader 跟 GPLv2 的 QEMU 处于同一进程）仍未处理，由 #14 判断。

## 5. Linux guest 输入

| 文件 | 内容 | 来源 |
| --- | --- | --- |
| `Image` | 内核 Alpine `6.18.52-0-virt` | Alpine 3.23 netboot，见 [miniguest-build-sources.md](../prototypes/miniguest-build-sources.md) |
| `initramfs.gz` | 写租约 initramfs：BusyBox、补入的 9P 等模块、租约 `/init` 和 guest agent | 见下文“initramfs”；r28 的 SHA256 以 `5ab1acf5` 开头 |
| `system.raw` | 1 GiB 只读 ext4 系统盘，含 Debian 13 用户态、Node `24.21.0` 和 Git `2.47.3` | 见下文“system.raw” |
| guest agent | 租约、取消和撤销协议，开发服务器转发（4501），guest 命令的 Git 配置隔离 | `runtime/guest-agent/agent.cjs`，打进 initramfs |

`Image` 和 `system.raw` 的 SHA256 记在 [plan500-darwin.md](../research/plan500-darwin.md) 的输入表里。表中的 initramfs 是更早的探针版本；之后 guest agent 每改一次（例如 #23 加开发服务器转发），initramfs 就重新生成一次，所以以构建收据为准。

App 构建时逐个核对这些文件的 SHA256，见 `runtime/app/build.py`，还要求 initramfs 中的 guest agent 与已提交的 `agent.cjs`、`init.sh` 一致。用户盘不随 IPA 分发，也不会被覆盖。

### system.raw

`system.raw` 由 `runtime/build-runtime.py` 生成。该脚本自 `3235e01` 起未改动，与已退役的旧 App 用的是同一份系统盘。

- **构建环境**：2026-10-04，隔离的 Lima Ubuntu arm64 虚拟机，工作目录在区分大小写的 ext4 上。
- **参数**：`--lock runtime/inputs.lock.json --harness <目录> --system-mib 1024 --user-mib 8 --memory-mib 2048`，另给出 `--inputs`、`--output`、`--mke2fs`、`--unsquashfs`。`--harness` 是按 `runtime/harness-package-lock.json` 执行 `npm ci` 得到的目录。
- **收据**：脚本写出 `build-receipt.json`。其中 `inputManifestSHA256`（`21ec2367…`）与已提交的 `runtime/inputs.lock.json` 一致，`harnessLockSHA256`（`1a60fdd7…`）与 `runtime/harness-package-lock.json` 一致。

所有下载输入都由 `runtime/inputs.lock.json` 锁定 URL 和 SHA256：

- **Debian 13 arm64**：135 个 `.deb`，对应 93 个源码包，取自 snapshot.debian.org 的 `20261003T000000Z` 快照。脚本只解出 `data.tar`，不运行维护者脚本，去掉 `/usr/share/locale`，保留 `/usr/share/doc/*/copyright`。`/usr/bin/sh` 链接到 bash。
- **Node**：官方 `node-v24.21.0-linux-arm64`，装在 `/opt/node`。
- **内核模块**：Alpine `6.18.52-0-virt` 的 modloop，与 `Image` 同一版本。
- **`/opt/harness`**（约 537 MB）：上面那棵官方 `@deepseek-ai/dsh@0.2.0-rc.2` npm 树，加上 `runtime/guest` 的脚本和示例。脚本改了其中两个官方客户端文件（`patch_client_bridges`）。App 的 shell 只用 guest 里的 Debian 用户态和 Node，不运行 `/opt/harness`，但它在系统盘里，所以随 IPA 分发。

`mke2fs` 没有固定 UUID、hash seed 和时间戳，所以重跑同样的配方得不到逐位相同的镜像。分发用的镜像必须连同 `build-receipt.json` 原样归档；私有副本目前在 Lima 虚拟机和忽略的 `build/` 中。

### initramfs

App 用的 `initramfs.gz` 由 `runtime/prepare-guest.py` 在 Linux 上生成（r28 及以前由当时的原型脚本 `plan500-darwin/run.py prepare` 生成，步骤相同）：

1. 核对 `build-runtime.py` 产出的 `Image`、`initramfs.gz`、`system.raw` 与其收据一致，核对 modloop 与锁文件一致。
2. 解开正式 initramfs（BusyBox），从 modloop 补入 `virtio_blk`、`virtio_net`、`ext4`、`overlay`、`9p`、`9pnet_virtio` 及其依赖，共 13 个模块。
3. 放入 `runtime/guest-agent/init.sh` 作为 `/init`、`agent.cjs`，以及一个每次构建随机生成的 token。
4. 用 `cpio newc` 打包，gzip 的 mtime 固定为 0。

因为 token 每次随机，initramfs 也不能逐位重现，需要与 `inputs.json` 一起归档。`/init` 以只读方式挂载 `system.raw`，叠一层 overlay，挂上 9P 工作区，再 chroot 进去运行 guest agent。

macOS 版 App 使用本机 Homebrew 的 `qemu-system-aarch64`，不随包分发，因此不属于本清单。

## 6. 可重建的构建输入

- **Swift**：`ios/HarnessApp/Package.swift`。没有外部 Swift 包依赖。
- **Worker**：上面的锁文件和 `runtime/app/prepare.mjs`。
- **执行器**：[linux-executor-build-sources.md](../prototypes/linux-executor-build-sources.md)。UTM 官方 CI artifact 会过期，二进制和对应源码需要自行归档（[runtime-licensing.md](../research/runtime-licensing.md)）。
- **guest**：`runtime/inputs.lock.json`、`runtime/harness-package-lock.json`、`runtime/build-runtime.py`，`runtime/prepare-guest.py` 和 `runtime/guest-agent/`。执行器由 `runtime/prepare-executor.py` 整理。`system.raw` 和 initramfs 不能逐位重建，需归档成品和收据（第 5 节）。随 GPL 组件提供源码时，Debian 源码包按同一快照取得。
