# DeepSeek Harness for iPad

在 iPad 本地打开工作区、编辑文件、运行命令和预览项目。启动时可以先在 SwiftUI 输入框写草稿，完整的 [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) 工作台和 Linux 在后台各自准备。项目由社区独立维护，和上游没有隶属关系。

**[下载 1.1.0 Beta 3](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.3)** · [安装与重建](runtime/release/README.md#公开的-beta-3) · [联网复测](docs/validation/ipad-network.md) · [启动实测](docs/validation/native-startup-ipa.md) · [文档导航](docs/README.md)

Beta 3（构建号 4）修复了 iPad 键盘弹出后工作台底部大面积留白和发送按钮被遮挡的问题。终端可用拼音连续选字、按整字退格，用 Ctrl+C 中断命令。聊天和轨迹会提示如何补填模型密钥。详见[键盘复测与发行包核对](docs/validation/issue23-keyboard.md)。

## 在自己的 iPad 上使用

**安装 Beta 3 请使用同一发布页源码包里的签名工具。** 开发版脚本要求新版工作台清单，会拒绝旧 IPA。收到本地开发包时，请按[开发包校验和签名说明](runtime/release/README.md#本地开发包)操作，跳过下方公开版下载步骤。

1. 下载[未签名 IPA（约 186 MiB）](https://github.com/lvivvde/deepseek-harness-ipad/releases/download/v1.1.0-beta.3/DeepSeekHarness-1.1.0-unsigned.ipa)、[项目源码与签名工具](https://github.com/lvivvde/deepseek-harness-ipad/releases/download/v1.1.0-beta.3/DeepSeekHarness-1.1.0-project.tar.gz)和[校验和](https://github.com/lvivvde/deepseek-harness-ipad/releases/download/v1.1.0-beta.3/SHA256SUMS)。前三个 Beta 的文件名相同，请把同一发布页的三项放在一个新目录里。先[校验源码包和 IPA](runtime/release/README.md#校验安装文件)，两项都显示 `OK` 后再解开源码包，进入 `DeepSeekHarness-1.1.0/` 目录。只安装现成包时无需下载其余四份依赖归档。
2. 公开包面向 arm64 iPad，部署目标为 iPadOS 16.0。在 Mac 上用 [Xcode 为开发设备签名](https://developer.apple.com/documentation/xcode/distributing-apps-to-your-development-devices)，在解开的源码目录中按[签名和安装步骤](runtime/release/README.md#签名和安装)操作。并排安装要换用设备上尚未使用的 Bundle ID。只有准备更新原应用时才沿用原团队和标识，先保存草稿并备份工作区。
3. 打开 App 后可以直接输入。点击「放入会话」或按 ⌘↩ 把草稿放入官方编辑器，检查工作区、权限和模型后再发送。首次使用按工作台提示配置 Key，Key 只在本次进程中保留。重启前请另存工作台里还没发送的文字。若只看到快捷栏，使用拼音输入法时可点左侧「拼」再选「显示键盘」。

Beta 1 在一台 iPad 上的 9 次独立进程启动中，原生输入框挂载中位数为 **69 毫秒**，工作台编辑器就绪为 **1.127 秒**。同一项目 Mac 版按相同工作台标准测得 **1.274 秒**。[测量方法与限制](docs/validation/native-startup-ipa.md)区分输入框布局、首次配置提示和 Linux 就绪时间。

| 操作 | iPad 入口 | 快捷键 |
| --- | --- | --- |
| 写草稿、恢复上次放入会话的副本 | 方框铅笔 | ⌘⇧E |
| 选工作区、打开目录、新建或导入文本 | 文件夹 | ⌘O |
| 保存文本，保留外部改动 | 文件编辑器 | ⌘S |
| 运行、停止单条 Linux 命令 | 终端图标 | ⌘⇧K |
| 保存会话、选择下次启动的 Linux 工作区、预览与许可 | 运行状态 | ⌘⇧I |

快捷键为应用内定义，独立外接键盘尚未做真机验收。工作台就绪时，空闲且空白的输入框会自动收起。「运行状态」可以设置启动时停留在原生草稿页。原生编辑器支持最多 512 KiB 的 UTF-8 文本。导入会先预览，保存时新建副本。交互终端、会话历史、插件和模型配置仍在官方工作台。

## 开发版新增功能

以下功能在本地开发版中，尚未随公开 IPA 发布。详见[开发版验证记录](docs/validation/parallel-optimization.md)。

- 在 iPad 的「工作区文件」里[备份当前项目](ios/HarnessApp/README.md#工作区备份)，点「导出」保存到 App 外。恢复时会新建工作区。**`.dshbackup` 未加密**，可能含 `.env`、Git 历史和配置、未提交改动，以及草稿列表中看不到的已写入文件草稿。聊天记录和输入框文字不在备份中。
- [启动时优先打开首选工作区](ios/HarnessApp/README.md#启动和工作区)，随后恢复其他项目。工作台沿用已保存的会话选择。
- 点工作台下方的时钟按钮[找回未发送的文字](ios/HarnessApp/README.md#键盘和草稿)。只剩快捷栏时可按提示展开键盘。
- 在「运行状态 → [网络检查](ios/HarnessApp/README.md#网络检查)」查看模型密钥配置和 Linux 绑定。点按检查按钮可读取 GitHub 公开主干。要确认 Git 远端连通性，需在仓库中另行查询。

**更新或换机前请先另存重要内容。** 删除 App 会同时删除容器内的项目和本机备份。Beta 3 没有整工作区备份入口，可先经「文件」导出重要文本，另行保留未发送的文字和未推送的代码。

## 运行方式与边界

Swift 管理原生工作区、只读 Git、调用授权和模型网络请求。官方 0.2.0-rc.2 的前端和实验 Worker 在 WKWebView 中运行。无 JIT 的 QEMU 在 App 内运行 arm64 Linux，经 9P 访问同一工作区。每次启动只能绑定一个 Linux 工作区。命令运行、后台切换和插件有[兼容限制](docs/design/capability-declaration.md)。详见 [ADR 0003](docs/adr/0003-native-worker-with-project-linux.md)。

无需远程 Mac 执行项目命令。App 不含模型权重。模型请求、下载依赖、访问远程 Git 等操作需要网络。请只运行可信项目和插件，先备份重要文件。此版本针对开发者自签，未通过 App Store 审核。

## 从源码构建

```sh
git clone --branch v1.1.0-beta.3 https://github.com/lvivvde/deepseek-harness-ipad.git
cd deepseek-harness-ipad
make doctor
```

以上命令检出 Beta 3，请用该标签的源码和工具，按[公开版本重建说明](runtime/release/README.md#重建未签名包)准备输入。开发版需从同一份源码重新生成[工作台、Linux 系统盘和 guest](runtime/README.md)，再[编译 App](ios/HarnessApp/README.md#构建)。旧版系统盘的目录权限可能导致只读预览服务找不到 Node，即使终端能运行 Node 也应更新系统盘。

| 命令 | 作用 |
| --- | --- |
| `make web` | 从固定的官方包生成网页资源 |
| `make app` | 构建 macOS App，Linux 使用本机 Homebrew QEMU |
| `make ipad` | 构建未签名 iPad App，嵌入准备好的执行器 |
| `make test` | 运行无需设备的 Swift、Node 和 Python 测试 |
| `make check` | 检查脚本语法与 Git 空白错误 |

本项目自有代码采用 [MIT](LICENSE)。原生 Git 移植、QEMU、Linux 和其他上游组件分别保留其许可证。分发说明见[组件清单](docs/design/distribution-components.md)。开发入口见[环境与测试](docs/development.md)和[交接记录](docs/agents/handoff.md)。[第一阶段路线图](https://github.com/lvivvde/deepseek-harness-ipad/issues/15)已关闭，未验证的场景单独列在验收记录里。
