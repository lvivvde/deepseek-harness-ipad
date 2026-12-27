# DeepSeek Harness for iPad 文档

当前预发布版为 [1.1.0 Beta 4](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.4)。见[启动、键盘、工作区与联网实测](validation/parallel-optimization.md)和[发行包核对](validation/parallel-optimization.md#beta-4-发行包核对)。历史记录包括 [Beta 3 键盘与中文终端输入](validation/issue23-keyboard.md)、[Beta 2 联网复测](validation/ipad-network.md)和[第一阶段路线图](https://github.com/lvivvde/deepseek-harness-ipad/issues/15)。

## 安装与使用

| 要做的事 | 从这里开始 |
| --- | --- |
| 安装公开 IPA、更新现有安装 | [用自己的团队签名](../runtime/release/README.md#签名和安装) |
| 安装本地开发版，并排保留已有应用 | [同批 IPA、源码和校验和](../runtime/release/README.md#本地开发包) |
| 写草稿、编辑文件、运行命令、切换 Linux 项目 | [App 操作与限制](../ios/HarnessApp/README.md#使用) |
| 导出项目、从 `.dshbackup` 恢复为新工作区 | [备份范围、敏感内容及限制](../ios/HarnessApp/README.md#工作区备份) |
| 找回未发送的文字、从快捷栏展开键盘 | [键盘和草稿](../ios/HarnessApp/README.md#键盘和草稿) |
| 确认哪些操作需要 Linux、哪些插件可以安装 | [能力声明](design/capability-declaration.md)和[插件实测](validation/issue23-plugins.md) |
| 理解启动时间、Linux 就绪时间与测试条件 | [Beta 4 启动对照](validation/parallel-optimization.md#启动对照)和[首版发行验收](validation/native-startup-ipa.md) |
| 排查对话、网页读取和 Git 拉取问题 | [Beta 4 网络检查](../ios/HarnessApp/README.md#网络检查)和[Beta 2 联网复测](validation/ipad-network.md) |
| 检查键盘留白、拼音选字和终端快捷键 | [拼音与工具栏](validation/parallel-optimization.md#独立真机对照-d73dea3)及[终端输入](validation/issue23-keyboard.md) |

## 开发与验证

- [Beta 4 验证记录](validation/parallel-optimization.md)汇总各阶段改动和验证范围。早期对照与后续优先级见[Beta 3 后的项目评估](validation/beta3-review.md)。
- [开发环境](development.md)列出 Xcode、构建输入和测试顺序。[运行时](../runtime/README.md)说明工作台、Linux 系统盘和执行器的构建方法。
- [架构决策](adr/0003-native-worker-with-project-linux.md)解释 Swift、官方 Worker 和 Linux 的分工。另见[术语](../CONTEXT.md)、[工作区耐久性](design/workspace-durability.md)、[会话恢复](design/session-recovery.md)和[命令调度](design/linux-plugin-scheduling.md)。
- [真机连接](validation/ipad-device-automation.md)和[独立 UI 测试](../runtime/acceptance/ipad/README.md)说明如何验证已安装的开发包。[开发交接](agents/handoff.md)记录未验证场景与复测优先级。
- [重建与重链接](../runtime/release/README.md#修改重新链接与安装)、[分发组件](design/distribution-components.md)和[许可核查](design/license-review-brief.md)对应当前发布的源码与声明。

## 如何解读旧记录

| 阶段 | 适用范围 |
| --- | --- |
| 完整 Linux 原型和旧 App | [早期路线图](https://github.com/lvivvde/deepseek-harness-ipad/issues/1)及[旧版维护记录](validation/ipad-signing-maintenance.md)中的独立用户盘、救援和迁移命令仅用于历史复核 |
| 原生工作区候选版 | [运行时关单](validation/issue17-closeout.md)、[TypeScript 项目 Git 闭环](validation/issue18-git-loop.md)及[终端、输入与前后台](validation/issue23-keyboard.md)记录当时的验收范围 |
| 单一 App 与公开版本 | [合并应用](design/single-app-plan.md)后，正式界面、重签包和重建结果分别记录。当前 [Vite 与热更新](validation/issue23-preview-hmr.md)同时列出旧版与新版数据 |

`docs/research/` 和 `docs/prototypes/` 是研究归档。旧命令、机型结果和目录结构按当时版本保留。安装和构建请以相应版本的发布指南为准。
