# 开发环境

## 环境检查

在 Git 工作区根目录运行以下命令。已有 IPA 时，请按来源选择[本地开发包](../runtime/release/README.md#本地开发包)或[公开 Beta 4](../runtime/release/README.md#校验安装文件)的校验和签名步骤。

```sh
make doctor
make check
```

`doctor` 检查 Git、Swift、完整 Xcode、iOS SDK、模拟器工具、Node 和 Python 3，并提示 macOS 版要用的 Homebrew QEMU。缺少必需工具时以非零状态退出，不会安装软件或修改系统设置。`check` 检查脚本语法及暂存区、工作区的空白错误。

## 准备 Xcode

1. 安装完整 Xcode，首次打开并完成许可确认及组件安装。
2. 在 Xcode 设置中安装 iOS 平台。
3. 如果 `xcode-select -p` 仍指向 Command Line Tools，可只在当前终端指定 Xcode：

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
make doctor
```

Xcode 装在别处时调整路径。这个设置只影响当前终端；也可以在 Xcode 的 Locations 设置里选择完整 Xcode。

## 选择构建目标

按[运行时准备说明](../runtime/README.md#准备网页和测试依赖)安装两套锁定的 npm 依赖并运行 `make web`。Beta 4 的工作台和 Linux 系统盘均已变化。从旧版本切换时，按[重建顺序](../runtime/README.md#从-beta-3-切到-beta-4)重新生成工作台、系统盘、guest 和 App。复核或重签公开包请用对应发布标签的源码与工具。

| 目标 | 需要准备 | 运行 |
| --- | --- | --- |
| 无设备测试 | 工作台资源、Swift、Node 和 Python | 下方的 `make test` |
| macOS App | 工作台资源、`build/guest`，运行 Linux 时需要本机 QEMU | `make app` |
| iPad 未签名 App | 工作台资源、`build/guest` 和 `build/executor` | `make ipad` |
| iPad 开发版未签名 IPA | 另准备原始 Linux 输入、已核验的依赖源码和第三方声明，使用自建执行器 | [本地打包与核对](../runtime/README.md#开发版未签名-ipa) |

[Linux 系统盘](../runtime/README.md#构建-linux)需要在 Linux 上构建。iPad 的[执行器](../runtime/README.md#自建-ipad-执行器)在 Mac 上编译，若使用 `build/ios-executor/executor` 目录，直接给 `runtime/app/build.py` 传 `--executor build/ios-executor/executor`。`make ipad` 只生成 App。需要签名 IPA 时参阅[自行编译并安装](../ios/HarnessApp/README.md#签名并安装到-ipad)。

## 测试

在当前开发分支上，从干净检出开始可按以下顺序运行。复核旧版本时使用该标签中的说明。

```sh
make check-ipad
make dependencies
make web
make test
```

`make check-ipad` 使用 iOS 模拟器 SDK 构建 HarnessCore，并对 App 与独立 UI 测试做类型检查。无需模拟器设备、个人签名和 Linux 系统盘。`make test` 默认使用 `build/test-dependencies/harness/node_modules`，也可显式设置 `HARNESS_TEST_MODULES`。缺少生成资源或依赖时会提示准备步骤。

[仓库检查](../.github/workflows/check.yml)在 Linux 上检查脚本和空白，在 PR、主干推送和标签推送时另用 [macOS 运行器](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)执行上述四步。工作流用 [checkout](https://github.com/actions/checkout) 检出仓库，用 [setup-node](https://github.com/actions/setup-node) 和 [setup-python](https://github.com/actions/setup-python) 设置环境。实际点按、旋转、键盘、Linux 执行和真机签名要单独验收。

原生 Git 对照会逐字节比较标准错误输出。不同版本的 Git 对空嵌套仓库和索引锁的提示有差异。本机默认用 `/usr/bin/git`，CI 用[发行源码清单](../runtime/release/dependencies.py)锁定的 Git 2.54.0。要复现 CI 的对照环境，可在仓库根目录运行以下命令。

```sh
python3 runtime/release/build_test_git.py --fetch &&
HARNESS_TEST_GIT="$PWD/build/test-git/git" node --test runtime/native-git/test_native_git.mjs
```

若已有 `build/sources/extras/git-2.54.0.tar.xz`，可省略 `--fetch` 离线构建。脚本先核对源码包的 SHA-256，只在 `build/` 内编译测试程序。运行完整回归时也可以使用 `HARNESS_TEST_GIT="$PWD/build/test-git/git" make test`。

另用 `HARNESS_LIVE_REGISTRY=1 node --test runtime/app/test_pnpm.mjs` 检查五个真实插件样本的安装和拒绝结果。该项访问 npm，不调用模型。1.1.0 的[验收记录](validation/native-startup-ipa.md)区分默认测试、可选联网测试和真机结果。

可用 `HARNESS_LIVE_WEB_FETCH=1 swift test --package-path ios/HarnessApp --filter WebFetch` 检查 GitHub 返回的公开分支信息。这项检查不使用模型 Key，要求系统 DNS 返回公网地址。如果代理把域名解析成保留地址，原生读取会拒绝连接。参见 [iPad 联网复测与排查](validation/ipad-network.md)。

在设备上操作前先读[连接说明](validation/ipad-device-automation.md)。[独立 UI 测试](../runtime/acceptance/ipad/README.md)使用已经签名并安装的 App，执行时会重启其进程。

## 按改动定位测试

| 范围 | 维护入口 | 重点核对 |
| --- | --- | --- |
| 工作区恢复和备份 | [文件遍历](../ios/HarnessApp/Sources/Workspace/Files.swift)、[归档](../ios/HarnessApp/Sources/Workspace/WorkspaceArchive.swift)、[项目登记与发布](../ios/HarnessApp/Sources/Core/ProjectBackup.swift) | 同大小同修改时间的内容变化、残留文件隔离、写租约、冲突草稿、取消与恢复失败时保留原项目 |
| 项目打开和会话选择 | [AppHost](../ios/HarnessApp/Sources/Core/AppHost.swift)、[AppModel](../ios/HarnessApp/App/Sources/AppModel.swift)、[页面连接](../runtime/app/connector.js) | 首选项目损坏时其他项目仍可用，后台登记的空项目不会挤掉已保存的会话 |
| 工作台构建 | [打包脚本](../runtime/app/prepare.mjs)、[适配清单](../runtime/app/web-adaptations.json)、[构建检查](../runtime/app/build.py) | 脚本字节、调试路径、适配名称与顺序、打包文件摘要 |
| 网页和预览 | [原生网页检查](../ios/HarnessApp/Sources/Core/WebCheck.swift)、[预览探针](../ios/HarnessApp/Sources/Core/MeasureProbe.swift)、[系统盘生成](../runtime/build-runtime.py) | 网页取消与错误分类、服务提前退出、监听超时、严格权限掩码下只读用户能进入工具目录 |

准备好工作台后，可在仓库根目录只运行相关测试。完整回归仍用 `make test`。

```sh
swift test --package-path ios/HarnessApp --filter 'NativeWorkspaceTests|ProjectBackupTests|AppHostTests|MeasureProbeTests'
node --test runtime/app/test_startup.mjs runtime/app/test_bridge.mjs
python3 -m unittest discover -s runtime/app -p test_build.py
python3 -m unittest discover -s runtime/tests -p test_build_runtime.py
```

### 区分启动阶段

使用独立的 `HARNESS_CANDIDATE_ROOT`，启动时设置 `HARNESS_CANDIDATE_STARTUP=1`。每次启动后单独保存 `<数据根>/logs/startup.json`。各字段是从进程开始累计的毫秒数，不能相加。

- `input` 记录 iPad 原生输入框挂载。`projects` 记录首个工作区就绪，`allProjects` 记录全部工作区成功打开。
- `worker` 记录 Worker 安装完成。`workbench` 要等官方编辑器可编辑并经过绘制。若恢复到不带编辑器的标签页，这项可能缺失。
- 分开记录第一次建立基线和已有项目重开。比较多项目时固定首选项目和会话，在工作台就绪前避免主动打开「文件」或「运行状态」，这两个操作会促使其他工作区提前恢复。另测 Linux 就绪。

### 预览和离线重装

使用独立测试根。先把[固定 Vite 项目](../runtime/acceptance/vite-hmr/)打成归档，确保解包后根目录直接包含 `package.json`。以下命令取当前提交的样本。

```sh
mkdir -p build/preview-check/probe
git archive --format=tar --output=build/preview-check/probe/vite-hmr.tar HEAD:runtime/acceptance/vite-hmr
```

将归档放到目标 App 的 `<数据根>/probe/vite-hmr.tar`。每次启动只设置一个 `HARNESS_CANDIDATE_MEASURE` 阶段。用 `preview` 测试 Linux 启动、安装依赖、只读服务、HTTP 页面和 5 次热更新。监听端口与页面就绪共用 60 秒预算，服务提前退出与超时分别记录。判定条件见[预览阈值](validation/issue23-preview-hmr.md#阈值用户-2026-10-19-确认)。

`preview-warm` 会在新项目里先执行相同测试，首次 `npm ci` 需要能连接 npm。预览通过且服务已确认停止后，才在同一台虚拟机里用已有缓存执行 `npm ci --offline`。重装会替换 `node_modules`，不要拿个人项目试验。两次安装各自计时，都不计入预览阈值。读取 `probe/measure-preview-warm.json` 的 `done`、`passed`、`installMs` 和 `warmInstallMs`。它与 `probe/measure-preview.json` 分开保存，不能据此推断重启后仍有缓存。

两个阶段都要检查最终记录。即使页面和热更新成功，仍需 `terminal.closed`、`terminal.leaseReleased` 为真，`terminal.writerUnknown` 为假，且 `done`、`passed` 均为真。若写者状态未知，请先核实执行端是否已经结束，保留现场，避免自动解锁或重放命令。

## 凭据与签名

DeepSeek API Key 只在 App 里输入，只留在内存，App 重启后要重新输入。Git token 在 iPad 终端的 git 提示处输入。不要把 Key、token、签名团队、设备标识或描述文件写进仓库；私有签名文件、构建产物和设备证据都放在忽略的 `build/`。
