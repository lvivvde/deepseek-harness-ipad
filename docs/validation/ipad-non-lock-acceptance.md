# 2026-10-05 非锁屏补充验收

用户取消后续物理锁屏项目，要求把当前模拟能完成的检查做完。本轮以 main `da2d0aa` 的既有 guest 和 IPA 为基线，在 Linux/QEMU 的新临时盘、iPad Simulator 的独立菜单夹具，以及独立真机 UI runner 上验证。没有重打包、重装正式 App、卸载正式 App、操作 LinuxPrototype 或读取原 raw 用户盘。

**发现并修复两个源码缺口，但修复尚未进入当前已安装 IPA。** 真实长后台故障根因仍未确认，[Issue19](https://github.com/lvivvde/deepseek-harness-ipad/issues/19) 保持开放；8 小时及后续锁屏项目按用户要求取消，不计通过。先前真机的证据和限度见 [后台恢复记录](ipad-background-recovery.md)。

## 已完成的自动与隔离检查

| 范围 | 结果 | 证据与边界 |
| --- | --- | --- |
| Swift 核心行为 | 27 项通过 | 容量上下限、低空间拒绝扩容、互斥、恢复请求、时间与控制通道等。最后复跑仍为 27 项、0 失败。 |
| guest 集成 | 14 项通过，无跳过 | 使用固定官方 npm 依赖；含项目生命周期、旧会话不重建已删目录、终端/IME 桥接、HTTP/WS、备份故障和租约释放。普通沙箱拒绝本地端口时的失败不作为产品故障；授权监听后全部通过。 |
| 完整 Linux/QEMU | 16 个固定检查通过 | 全新临时盘，8→16→64 GiB 在线扩容保留数据和运行中的 Harness；工具真实执行、nano PTY、插件安装/组合、IPv4/IPv6 HTTP/WS、转发修复、备份冻结与中断解冻、重启、完整恢复、坏归档保护及回收站清空。 |
| 恢复故障注入 | 9 个固定检查通过 | 同一 VM 暂停/恢复、旧时间识别与同步、过期握手重试、丢转发、仅 Harness 退出后的重启、确认 VM 退出后保留盘。模拟不代表 iPad 锁屏通过，也没有在同一进程重新初始化 QEMU。 |
| 原生项目/回收站菜单 | 修复前失败，修复后浅色/深色通过 | 实际生产 widget 的独立 Simulator 截图 OCR；节点存在但未绘制文字的旧实现会失败。正式 App Simulator Debug 编译通过。 |
| 自制插件的工具调用 | 旧包失败，当前源码通过 | 官方 headless + 本地合成 Messages/SSE；检查工具实际进入请求，插件真实执行，下一次请求实际带回问候结果。没有使用用户 API Key；不代表外部模型或社区插件验收。 |
| 官方页面输入与模型回合 | 隔离模拟通过 | 实际键盘文本输入中文草稿；1366、768、600 像素宽度下输入可用且草稿保持。显式以合成端点启动的官方 Web 页面完成自制工具回合，约 1.827 秒显示预期回复；服务端记录 3 次请求、工具声明和真实插件结果。 |
| 官方页面整页重载 | 隔离模拟通过 | 中文未提交草稿在 reload 前后完全一致；终端页仍存在，截图复核旧显示内容保留。终端 Ctrl+C、文本粘贴、Enter 后，受控项目内的标记文件内容正确。不代替实体键盘或真实 IME 候选组合。 |
| 官方侧栏删除同步 | 隔离模拟通过 | 通过官方目录选择器登记自建工作区，确认侧栏行可见；使用生产 transfer API 将该项目移到回收站，侧栏自动移除对应行，无页面重载。仅操作自建临时盘，不代替正式 iPad 的同步验收。 |
| S 档依赖与本地开发步骤 | 部分通过 | 固定 React/TypeScript/Vite/Vitest 项目实际网络 clone、npm ci、linux-arm64 esbuild、脚本修改、Vitest 和 tsc 通过。脚本修改不替代真实模型开发和用户差异审阅。 |
| S 档推送 | 隔离远端通过 | 真实 Git 网络 push 到本轮自建 bare 仓库并比对 SHA；不登记为用户授权的外部远端推送。 |
| S 档项目归档 | 隔离导出/导入通过 | 自建项目归档导入另一个新 guest，再导出逐文件比对，源码和 `.git` 文件完全一致；不代替整个真实开发闭环后的 iPad 冷启动验收。 |
| React 预览与 Vite 更新通道 | 通过 | Chrome 实际渲染 React 页面，监听到 Vite WebSocket 的 connected/full-reload；两次保存后分别约 0.864、0.860 秒显示新标题。裸 Vite 夹具采用整页更新，没有据此宣称 React 热替换保留组件局部状态。 |
| Vite production build | 未通过本轮时限 | macOS 对照成功（27 模块，81 秒）；ARM64 guest 在清除编译缓存环境的独立构建中，180 秒仍停在 transforming，超时退出。小型 esbuild 同步/异步、Rollup 同步/异步探针均通过；根因未定，不能直接归因于某个原生依赖。 |
| 删除后的宿主回收 | 未观察到回收 | 测试盘默认 QEMU 参数下，写入 64 MiB、删除并 trim 后 allocated 未下降。不是 iPad 实测，不承诺自动打洞或压缩原盘。 |

Vite 最初的 HMR 失败在测试启动方式调整后消失：开发服务器改为非交互模式、标准输入来自 `/dev/null`，不再继承串口；同时清除了编译缓存环境。两项同时调整，未单独证明哪一项是原因，不据此修改生产转发代码。最初失败、包版本锁文件、后续 WS 事件和超时日志均保存在本地。

Web 模拟的第一版端点覆盖没有生效，合成占位 Key 得到 AUTH 失败；不登记为正式 App 的 API 故障。修正为在新临时 guest 的 Web 进程启动时显式传入本地端点后，前端和服务端闭环通过。第一轮逐字符终端输入未完成执行，只看到回显；Ctrl+C 清行后以真实文本粘贴和 Enter 复测，并读取受控标记文件证明执行。未把输入回显误记为终端通过。

宿主 allocated 最后一组测量为：写入前 112,832,512 字节，写入后 179,941,376 字节，删除/trim 后 182,804,480 字节。后台小量写入会影响差值；本轮只能说没有观察到宿主回收，不将 guest 可用空间与宿主 raw 占用混为一谈。

## 两个修复

1. 原生项目行的 UIButton 在弹出菜单时隐藏自身呈现，项目文字随之消失，但辅助功能节点仍存在。保留独立 SwiftUI 行标签，UIKit 透明按钮只负责锚定菜单和动作；项目和回收站行均做浅色/深色截图 OCR。测试独立于 QEMU 与正式用户数据，保存在 [原生菜单回归说明](https://github.com/lvivvde/deepseek-harness-ipad/blob/1290821f4f3930748df6dad84555c6e703a80d23/ios/HarnessApp/UITests/NativeMenu/README.md)。
2. 示例 `ipad-hello-plugin` 原先挂在提供 Agent 注册表的插件子分支下，其工具未进入实际 Agent 的模型面。改为与内置工具同层的 root 插件贡献。旧 guest 包在模型验收中明确报 `PLUGIN_NOT_ADVERTISED_TO_MODEL`；向新临时盘注入当前示例源码后，声明、执行及结果返回均通过。既有用户示例和 profile 不被自动覆盖；已经安装的旧示例仍需后续有意识地更新，不能把源码修复当作当前 iPad 已修复。

## 真机上没有破坏数据的补充观察

同一个已安装包的应用设置能看到逻辑容量、已分配占用、iPad 可用空间，以及备份/恢复入口。恢复入口在下方滚动区域，不能因首屏未出现就判断缺失。旋转后的输入区域可见，横屏约 730×37、竖屏约 708×37；中文测试草稿曾实际显示。最后一次检查保护非空输入，没有发送额外消息或清掉不能确定属于测试的草稿。

这些观察不证明真实低空间情形、完整硬件键盘/中文候选与组合输入、所有项目/配置/Git 历史/插件逐项完好，也不证明删除后宿主占用下降。原用户确认的未丢输入、正常回复与流式输出，以及先前约 30 分钟锁屏后的已有会话请求证据继续保留。

## 可复现命令

```sh
make test-app
make test-runtime
make check
# Linux；既有正式 guest 目录，但只新建临时用户盘。
python3 runtime/tests/boot-acceptance.py /path/to/guest
python3 runtime/tests/boot-acceptance.py /path/to/guest --recovery-only
# 默认检查包内旧示例；修复前的旧包应明确失败。
python3 runtime/tests/boot-acceptance.py /path/to/guest --plugin-model-only
# 验证当前示例源码，仅复制到本轮新临时盘。
python3 runtime/tests/boot-acceptance.py /path/to/guest --plugin-model-only \
  --plugin-source runtime/guest/examples/hello
# macOS，指定已经启动的 iPad Simulator；不选择真机。
python3 ios/HarnessApp/scripts/test-native-menu.py \
  --simulator <booted-Simulator-UUID> --output /tmp/native-menu-new
```

CLI 只报告固定诊断和结果，串口、完整请求及设备日志不公开。合成提供者不会调用真实 API，也不会无限要求未声明的工具。隔离实验的 raw 盘、浏览器、转发服务和 Git daemon 在结束后关闭。

## 未完成与取消

- 已取消：至少 8 小时及后续物理锁屏/重叠锁屏。没有重新计时或新建提醒；此前 30 分钟提醒保持暂停。
- 未证明：真实首次解锁恢复 ≤10 秒、实际时差 ≤2 秒、全部局部 UI 状态保持、App 被系统退出后的完整真机救援及原盘保留。
- 未完成：真实 iPad S 档七步（真实模型修改、用户差异审阅及外部远端推送）、指定社区插件的外部模型调用、实体键盘与中文 IME 候选组合、真机扩容/低空间/删除回收/完整备份恢复、8 GB 下限设备内存及安装占用。
- 当前正式 IPA 与签名未改变；截止仍为 **2026-10-10 21:11:14（北京时间）**。本轮修复需要后续合并与一次集中交付才能进入 iPad；每个新 PR 的合并须另获用户同意，不发布 GitHub Release。
