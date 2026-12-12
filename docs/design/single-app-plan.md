# 单一 App 与 Linux 系统盘精简

[1.1.0 Beta 1](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.1) 已完成两个阶段。现在只维护一个 DeepSeek Harness App。首次安装和更新见[签名指南](../../runtime/release/README.md#签名和安装)，实现入口见 [App 说明](../../ios/HarnessApp/README.md)。

## 合并应用

2026-10-21，[PR #72](https://github.com/lvivvde/deepseek-harness-ipad/pull/72) 将原候选 App 作为唯一应用入口，移除旧正式 App、研究 App 和旧数据导入器。保留默认 Bundle ID `org.lvivvde.harness.candidate`。自行签名请使用自己的唯一标识，后续更新沿用相同团队和 Bundle ID。切换团队或应用标识前先备份，不能假定新安装会继承原容器。

| 现有入口 | 用途 |
| --- | --- |
| [App/Sources](../../ios/HarnessApp/App/Sources/) | SwiftUI 入口、原生草稿、工作区文件、命令和完整官方工作台 |
| [Sources/Core](../../ios/HarnessApp/Sources/Core/) | 项目登记、原生工作区网关、会话恢复、插件和 Linux 生命周期 |
| [runtime/app](../../runtime/app/) | 工作台适配、Worker 桥接和 Xcode 工程生成 |
| [runtime/release](../../runtime/release/) | 执行器构建、未签名 IPA 核查、重签及对应源码 |

[PR #73](https://github.com/lvivvde/deepseek-harness-ipad/pull/73) 恢复了完整官方工作台。[PR #75](https://github.com/lvivvde/deepseek-harness-ipad/pull/75) 增加 iPad 原生输入入口。原生输入框显示后即可写草稿，工作台和 Linux 并行准备。选择「放入会话」后仍由用户在工作台发送。

## 精简 Linux

2026-12-13，1.1.0 将只读系统盘从 1,024 MiB 缩至 512 MiB，移除 `/opt/harness` 中重复的官方依赖。官方 Worker 使用 App 内的网页资源。Linux 继续提供 Node、pnpm、Git、终端和开发服务器。iPad 执行器由 QEMU、GLib 和 libslirp 三个自建框架组成。

未签名 IPA 为 194,127,987 字节，包内文件解开后约 633 MiB。公开包经本地重签、覆盖安装，真机复验了工作区文件、命令、预览和热更新。完整 Git 获取到推送的六步验收来自较早的候选版。参见[当前运行时](../../runtime/README.md)、[发布版验收](../validation/native-startup-ipa.md)与[小型项目 Git 闭环](../validation/issue18-git-loop.md)。

## 历史记录

[原始提案](https://github.com/lvivvde/deepseek-harness-ipad/blob/111817fc9c11dd18ad946bdca662e58eb369a0ea/docs/design/single-app-plan.md)保留当时的目录取舍和体积预估。[合并前的源码](https://github.com/lvivvde/deepseek-harness-ipad/tree/1290821f4f3930748df6dad84555c6e703a80d23)包含已退役的原型及旧 App。
