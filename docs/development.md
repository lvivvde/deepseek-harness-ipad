# 开发环境

## 环境检查

在 Git 工作区根目录运行以下命令。只想安装现成的 IPA 时，直接使用[签名与安装指南](../runtime/release/README.md#签名和安装)。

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

先按[运行时准备说明](../runtime/README.md#准备网页和测试依赖)安装两套锁定的 npm 依赖并运行 `make web`。开发时使用主干，复核公开包时使用同一发布标签。

| 目标 | 需要准备 | 运行 |
| --- | --- | --- |
| 无设备测试 | 工作台资源、Swift、Node 和 Python | 下方的 `make test` |
| macOS App | 工作台资源、`build/guest`，运行 Linux 时需要本机 QEMU | `make app` |
| iPad 未签名 App | 工作台资源、`build/guest` 和 `build/executor` | `make ipad` |
| iPad 可分发的未签名 IPA | 另准备已核验的源码与第三方声明，使用自建执行器 | [发布构建与审计](../runtime/release/README.md#重建未签名包) |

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

另用 `HARNESS_LIVE_REGISTRY=1 node --test runtime/app/test_pnpm.mjs` 检查五个真实插件样本的安装和拒绝结果。该项访问 npm，不调用模型。1.1.0 的[验收记录](validation/native-startup-ipa.md)区分默认测试、可选联网测试和真机结果。

可用 `HARNESS_LIVE_WEB_FETCH=1 swift test --package-path ios/HarnessApp --filter WebFetch` 检查 GitHub 返回的公开分支信息。这项检查不使用模型 Key，要求系统 DNS 返回公网地址。如果代理把域名解析成保留地址，原生读取会拒绝连接。参见 [iPad 联网复测与排查](validation/ipad-network.md)。

在设备上操作前先读[连接说明](validation/ipad-device-automation.md)。[独立 UI 测试](../runtime/acceptance/ipad/README.md)使用已经签名并安装的 App，执行时会重启其进程。

## 凭据与签名

DeepSeek API Key 只在 App 里输入，只留在内存，App 重启后要重新输入。Git token 在 iPad 终端的 git 提示处输入。不要把 Key、token、签名团队、设备标识或描述文件写进仓库；私有签名文件、构建产物和设备证据都放在忽略的 `build/`。
