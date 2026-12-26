# iPad 联网复测与排查

2026-12-26，适用于 [1.1.0 Beta 2](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.2)。[Beta 1](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.1) 不含这些改动。仅重签旧包不会更新网页工具和 Linux。

## 先区分哪一步失败

| 现象 | 如何核对 |
| --- | --- |
| 启动后提示添加 API Key | 模型 Key 只在当前进程内有效。完整重启后要重新输入。网页读取和 Git 不会收到模型 Key。 |
| 对话成功，网页读取报 `node:dns/promises.lookup is not available in the worker host` | 旧版 Worker 缺少 Node 的 DNS 和 HTTP 传输。修复版让 Swift 解析域名和发起匿名请求，官方工具继续处理地址、重定向、文本和大小限制。 |
| 搜索能返回链接，但读取某个网页被拒绝 | 搜索和读取使用不同工具。读取只支持公开 HTTP(S) 地址，拒绝非公网解析结果和跨源跳转。本次复测没有更改 iPad 的局域网权限。 |
| 能对话，拉取项目时失败 | 先看「运行状态」里 Linux 当前状态和绑定的工作区，再用下方只读命令查询远端。旧版本还会在第 60 秒提前结束命令。 |
| 「上次失败」有记录，同时显示「就绪」 | 前者是历史诊断。当前会话恢复受阻、Linux 失败或写入者未确认时才需要处理。结果未知的旧命令不会自动重放。 |

在原生「运行命令」或工作台终端内查询公开主干。每次可单独执行一行。第二行只为当前请求指定 HTTP/1.1，适合遇到 HTTP/2 帧错误或 `GnuTLS recv error (-110)` 时对照。两行均不改仓库内容或永久配置。

```sh
git ls-remote https://github.com/lvivvde/deepseek-harness-ipad.git refs/heads/main
git -c http.version=HTTP/1.1 ls-remote https://github.com/lvivvde/deepseek-harness-ipad.git refs/heads/main
```

克隆时指定一个新子目录，避免已有文件使 `git clone … .` 失败。原生「运行命令」每次最多运行 2 分钟。预计时间更长时可用工作台交互终端。失败后先检查目标目录和 `git status`，再决定是否继续，避免自动重放写操作。

## 真机复测

真机使用基于 `70aa1fe` 的开发包。其构建号沿用 2，便于和旧包直接比较。下方单独列出公开构建号 3 的核验结果。

- 使用同一开发团队和 App 标识覆盖安装。模型对话、项目克隆和 Linux 检查在独立临时目录进行。未变更系统网络设置、永久 Git 配置或证书校验。
- 使用真实模型对话核实工具输出。旧版的 `WebSearch` 返回 8 个来源，`WebFetch` 在 DNS 阶段失败。修复版的 `WebFetch` 读取 GitHub 主干引用和 Example Domain，均返回 HTTP 200，内容未截断。模型回复含完整提交号及正确的网页标题，提示词没有提供答案。
- 单独通过 Swift 访问 GitHub、npm、Apple 和 Example Domain，检查状态码与预期正文。四项均通过。两轮 Linux 内的 DNS、Git 和 npm 检查也通过。
- 用同一组命令先等待 63 秒再拉取小型公开仓库。旧版在一分钟时超时，修复版用时 72 秒并成功退出。另在 Harness 的副本上从 `1d1271d` 快进到 `70aa1fe`，更新 30 个文件，耗时 74 秒。核对 236 个跟踪文件、Git 树、工作区状态、两份文件摘要与 `git fsck`。
- 默认 Git 和单次指定 HTTP/1.1 在三个同时段共 6 次查询均成功。再分别浅克隆此仓库，耗时 23 秒与 34 秒。两边都能 `pull --ff-only` 并通过完整性检查。原生文件面板可以打开新克隆的 README。

上述真机对话和项目读写在首个修复包上完成。最终安装包只再调整了运行状态提示。两个包的工作台、Swift 核心和 Linux 输入一致，未再次调用计费模型。已清理隔离测试目录和运行器，按通常方式启动 App。

最终安装包还在日常使用的默认工作区进行了只读复测。先备份该项目和核对文件摘要。Linux 已就绪，历史中断记录仍在，没有待释放的写入锁，也没有重放旧命令。第一次查询遇到 `GnuTLS recv error (-110)`。用上面的第二行查询成功，随后重新用第一行也成功，两次都返回 `70aa1fef0cface3056bfdd4fe70e1fd0cc56b558`。复测后工作区文件和项目资料与备份一致。

## Beta 2 发行包核对

[未签名 IPA](https://github.com/lvivvde/deepseek-harness-ipad/releases/download/v1.1.0-beta.2/DeepSeekHarness-1.1.0-unsigned.ipa) 的版本为 `1.1.0 (3)`，共 194,151,014 字节。SHA-256 为 `2bc8885bfaa6f5032bbaa49d35fa16bfba0e70aa817e334198a08b26cc9d15ea`。

- 发行包与最后一次装机包的 143 个工作台和 Linux 资源文件逐一相同，Swift 核心文件的摘要也相同。原生界面源码只有开源许可页的链接改到 Beta 2，构建号和随包声明已同步更新。未用构建号 3 再次调用计费模型。
- `runtime/release/audit.py` 复核了 ZIP 结构、4 个可执行文件、318 个工作台包、731 条离线声明、系统盘、启动文件和个人标识。自签脚本的解包与版本检查通过。请使用[本版源码和工具](https://github.com/lvivvde/deepseek-harness-ipad/releases/download/v1.1.0-beta.2/DeepSeekHarness-1.1.0-project.tar.gz)。
- 本地测试通过 310 项，另跳过 2 项可选联网测试。4 份上游源码归档经重建复读，908 项输入通过校验。归档和 `sources.json` 与 Beta 1 逐字节一致。Worker、原生代码与 guest agent 的修改在项目源码包内。

## 验证边界

早先出现过 GitHub 的 HTTP/2 帧错误、连接超时和 npm 请求失败。两种协议都出现过超时，保留 Git 的默认协商。上述样本不能代表所有网络，也没有使用私有 Git 凭据或测试推送。macOS 当前网络把 GitHub 域名解析成非公网地址，单独开启的联网测试返回 `WEB_BLOCKED_URL`，同一地址已在 iPad 验证成功。

Swift 传输使用 HTTP/1.1，请求未压缩内容，单次读取以 5,000,000 字节为限。仅返回供官方工具处理的响应字段，网页没有浏览器的登录 Cookie。强制压缩、必须登录或要求浏览器执行脚本的站点不在本次验证范围。独立 UI 测试运行器本次未能启动，跨一分钟的回归由真机原生命令面板执行。
