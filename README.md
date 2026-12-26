# DeepSeek Harness for iPad

在 iPad 本地打开工作区、编辑文件、运行命令和预览项目。启动时可以先在 SwiftUI 输入框写草稿，完整的 [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) 工作台和 Linux 在后台各自准备。项目由社区独立维护，和上游没有隶属关系。

**[下载 1.1.0 Beta 3](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.3)** · [安装与重建](runtime/release/README.md) · [联网复测](docs/validation/ipad-network.md) · [启动实测](docs/validation/native-startup-ipa.md) · [文档导航](docs/README.md)

Beta 3（构建号 4）修复了 iPad 键盘弹出后工作台底部大面积留白和发送按钮被遮挡的问题。终端可用拼音连续选字、按整字退格，用 Ctrl+C 中断命令。聊天和轨迹会提示如何补填模型密钥。详见[键盘复测与发行包核对](docs/validation/issue23-keyboard.md)。

## 在自己的 iPad 上使用

1. 下载[未签名 IPA（约 186 MiB）](https://github.com/lvivvde/deepseek-harness-ipad/releases/download/v1.1.0-beta.3/DeepSeekHarness-1.1.0-unsigned.ipa)、[项目源码与签名工具](https://github.com/lvivvde/deepseek-harness-ipad/releases/download/v1.1.0-beta.3/DeepSeekHarness-1.1.0-project.tar.gz)和[校验和](https://github.com/lvivvde/deepseek-harness-ipad/releases/download/v1.1.0-beta.3/SHA256SUMS)。前三个 Beta 的文件名相同，请从同一发布页下载这三项。解开项目源码包，进入 `DeepSeekHarness-1.1.0/` 目录。只安装现成包时无需下载其余四份依赖归档。
2. 公开包面向 arm64 iPad，部署目标为 iPadOS 16.0。请在 Mac 上用 [Xcode 为开发设备签名](https://developer.apple.com/documentation/xcode/distributing-apps-to-your-development-devices)。仓库提供[本地签名工具](runtime/release/README.md#签名和安装)，可以直接处理下载的 IPA。更新时保留原团队和 Bundle ID，避免删除原 App 或丢失容器数据。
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

## 运行方式与边界

Swift 管理原生工作区、只读 Git、调用授权和模型网络请求。官方 0.2.0-rc.2 的前端和实验 Worker 在 WKWebView 中运行。无 JIT 的 QEMU 在 App 内运行 arm64 Linux，经 9P 访问同一工作区。每次启动只能绑定一个 Linux 工作区。命令运行、后台切换和插件有[兼容限制](docs/design/capability-declaration.md)。详见 [ADR 0003](docs/adr/0003-native-worker-with-project-linux.md)。

无需远程 Mac 执行项目命令。App 不含模型权重。模型请求、下载依赖、访问远程 Git 等操作需要网络。请只运行可信项目和插件，先备份重要文件。此版本针对开发者自签，未通过 App Store 审核。

## 从源码构建

```sh
git clone --branch v1.1.0-beta.3 https://github.com/lvivvde/deepseek-harness-ipad.git
cd deepseek-harness-ipad
make doctor
```

按 [运行时输入](runtime/README.md) 准备依赖和 Linux 系统盘，再用 [App 构建说明](ios/HarnessApp/README.md) 编译。在 [发布指南](runtime/release/README.md) 中可以找到自建执行器、离线声明、未签名包及对应源码的核查步骤。

| 命令 | 作用 |
| --- | --- |
| `make web` | 从固定的官方包生成网页资源 |
| `make app` | 构建 macOS App，Linux 使用本机 Homebrew QEMU |
| `make ipad` | 构建未签名 iPad App，嵌入准备好的执行器 |
| `make test` | 运行无需设备的 Swift、Node 和 Python 测试 |
| `make check` | 检查脚本语法与 Git 空白错误 |

本项目自有代码采用 [MIT](LICENSE)。原生 Git 移植、QEMU、Linux 和其他上游组件分别保留其许可证。分发说明见[组件清单](docs/design/distribution-components.md)。开发入口见[环境与测试](docs/development.md)和[交接记录](docs/agents/handoff.md)。[第一阶段路线图](https://github.com/lvivvde/deepseek-harness-ipad/issues/15)已关闭，未验证的场景单独列在验收记录里。
