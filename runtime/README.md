# 运行时与构建输入

1.1.0 在 App 进程内运行无 JIT 的 arm64 QEMU。Linux 负责项目命令、Git 写操作和开发服务器。官方 Harness 运行在 WKWebView 里，启动、草稿和文件操作独立于 Linux。已有未签名 IPA 时，请按来源选择[本地开发包](release/README.md#本地开发包)或[公开 Beta 4](release/README.md#校验安装文件)的步骤。

## 从 Beta 3 切到 Beta 4

已有 Beta 3 时，请保留原版的源码、签名工具和校验和。重建 Beta 4 请准备干净的 `v1.1.0-beta.4` 源码目录，Mac 和 Linux 使用同一提交。`make web`、`make app` 和 `make ipad` 会分别替换 `build/app/Web`、`build/app/app` 和 `build/app/ipad` 中已有的生成物及收据。复用旧目录前请先另存需要保留的产物。

1. 在 Mac 上按下节准备依赖，重新运行 `make web`。
2. 在 Linux 上运行下方的三个构建脚本，生成输入、只读系统盘和 `build/guest`。把新 guest 连同 `inputs.json` 一起带回 Mac。
3. 在 Mac 上用同一套工作台和 guest [重新编译 App](../ios/HarnessApp/README.md#构建)。制作[开发版未签名 IPA](#开发版未签名-ipa)时还要重新生成离线声明并核对实际打包内容。给原 IPA 重新签名不会更新里面的资源。

## 准备网页和测试依赖

在仓库根目录操作。建议使用 Node 24 和 Python 3.11 以上版本。本次实测环境为 Node 24.20.0、Python 3.13.18、Xcode 27.3。`npm ci` 会按锁文件重建指定目录中的依赖。

```sh
make dependencies
make web
```

`make dependencies` 将两组清单和锁文件复制到 `build/test-dependencies/harness`、`build/worker-dependencies`，分别运行 `npm ci --ignore-scripts`。它会重建这两个目录的 `node_modules`。使用旧版本标签时，按对应版本的说明准备依赖。

`app/prepare.mjs` 使用独立的临时 home 运行官方 CLI 的配置导出。它生成 `build/app/Web`，保留官方前端、Worker、插件通道及原生 Git 脚本。`web-receipt.json` 列出改写和文件 SHA-256。修改过或掺有其他文件的旧输出目录会被拒绝。另选目录可运行 `node runtime/app/prepare.mjs --out build/another/Web`，后续构建和核对脚本也要传 `--web build/another/Web`。`make app`、`make ipad` 和 `make test` 仍使用默认路径。

Beta 4 的[工作台清单](app/web-adaptations.json)有 31 项。生成器写入收据，`app/build.py` 按顺序逐项比对，再检查文件集合与摘要。出现 `WEB_ADAPTATIONS_REFUSED` 时先核对源码版本与网页根目录。从旧版升级请重新生成整套工作台。给公开 IPA 重签请改用对应发布页的工具。手改收据会让记录与实际脚本不符。新增适配及依赖来源见[组件清单](../docs/design/distribution-components.md#beta-4-分发变化)。

## 构建 Linux

`inputs.lock.json` 锁定 Debian 快照 `20261003T000000Z` 的 136 个软件包、Alpine 内核、modloop 和 Node 24.21.0。工作台已包含 Harness，系统盘只单独补入锁定的 pnpm 包，移除了旧的 `/opt/harness`。公开 Beta 3 的只读系统盘为 512 MiB。Beta 4 让内容与权限相同的 Node 头文件共享磁盘空间，保留全部路径。下方命令明确指定 448 MiB，不改变旧构建命令的默认容量。

Beta 3 只读系统盘中的部分父目录权限过窄，终端能运行 Node 时，只读预览服务仍可能报 `node: not found` 或权限不足。Beta 4 的 `build-runtime.py` 为归档未显式列出的父目录设置 `0755`，包括 Node 和 pnpm 所需的路径。保留原有显式权限。新盘在 `umask 022` 和 `077` 下构建时，路径、内容和权限一致。磁盘元数据可能不同，每份镜像按自己的收据核对。已有项目目录的权限不会因此改变。

从 Beta 2 更新时需重新准备 Linux 输入、系统盘、启动文件和开源声明。新增的 `libc-bin` 与 `libc6` 版本一致，提供 `C.UTF-8` 字符数据。构建会检查 `/usr/lib/locale/C.utf8/LC_CTYPE`。在真机交互终端运行 `locale charmap` 应显示 `UTF-8`，再用拼音选字和退格验证行编辑。验收步骤见[键盘和中文输入法](../docs/validation/issue23-keyboard.md)。

先准备 `build/sources/cache/pnpm.tgz`。可从校验通过的 Beta 4 归档 `DeepSeekHarness-1.1.0-sources-linux.tar` 中取出 `sources/cache/pnpm.tgz`。没有缓存或归档时，在 Mac 上完成 `make web` 后，从仓库根目录运行以下命令。它会下载并校验整套依赖源码，后续打包时可复用。

```sh
python3 runtime/release/dependencies.py build/sources --web build/app/Web --fetch
```

把 `pnpm.tgz` 放到 Linux 仓库的 `build/sources/cache/pnpm.tgz`。在区分大小写的文件系统中构建，需 Python 3.11+、ar、cpio、mke2fs、unsquashfs。`build/system` 和 `build/guest` 由脚本创建，不要预先创建。取得 guest 输入时，已有校验过的文件可用 `--cache` 复用。

```sh
python3 runtime/prepare-inputs.py build/inputs &&
python3 runtime/build-runtime.py --inputs build/inputs --lock runtime/inputs.lock.json \
    --pnpm-archive build/sources/cache/pnpm.tgz --output build/system \
    --mke2fs /usr/sbin/mke2fs --unsquashfs /usr/bin/unsquashfs \
    --system-mib 448 --user-mib 8 --memory-mib 2048 &&
python3 runtime/prepare-guest.py --runtime build/system \
    --modloop build/inputs/modloop-virt --out build/guest &&
/usr/sbin/e2fsck -fn build/guest/system.raw &&
/usr/sbin/dumpe2fs -h build/guest/system.raw
```

把 `build/guest` 拷回 Mac 的同名目录。生成开源声明和审计时也需要原始 `build/inputs`。不同机器可从已核验缓存重新取得。保留收据，避免把整个 Linux 构建目录打包。

| 构建输入 | 进入 App 的内容 |
| --- | --- |
| `Image` | Alpine 6.18.52-0-virt 内核 |
| `system.raw` | 只读 ext4。Debian、Node、npm、pnpm、Git 等项目工具 |
| `initramfs.gz` | 校验并解压为 `initramfs.cpio`，包含 BusyBox、9P、overlay、virtio 模块和仓库里的 `guest-agent` |

`inputs.json` 记录文件及 agent 源码哈希。旧版自带 `token-private` 的输入会被拒绝，请重新制备。App 在每次进程启动时生成随机凭据，按 [Linux initramfs 规范](https://docs.kernel.org/driver-api/early-userspace/buffer-format.html)追加一个只供该次启动使用的 cpio 成员，启动后清理临时文件。IPA 没有静态通信密钥，也没有 `user.raw`。`guest/` 和 `--harness` 保留给旧构建与测试使用。

## 自建 iPad 执行器

在 Mac 上准备完整 Xcode、Python venv、make 和 Ninja。仓库路径不要含空格。若已用 `dependencies.py` 备齐源码，或已解开执行器源码归档，第一步可去掉 `--fetch`。

```sh
python3 runtime/release/executor_sources.py build/sources/cache --fetch &&
bash runtime/release/build-executor.sh build/sources/cache build/ios-executor 6 &&
python3 runtime/app/build.py --sdk iphoneos --executor build/ios-executor/executor
```

脚本从 10 个有 SHA-256 的源码输入构建三个框架。`build/ios-executor` 由脚本创建，不要预先创建。`make ipad` 默认读取 `build/executor`，要用该快捷命令可把 `build/ios-executor/executor` 拷到尚不存在的 `build/executor`。发布版本不依赖 UTM CI 的预编译 sysroot。`prepare-executor.py` 用于复核历史构建，不用于打包本次发布。

## 开发版未签名 IPA

在 Mac 上从当前开发分支的仓库根目录操作。按上文准备 `build/app/Web`、`build/guest`、原始 `build/inputs` 和 `build/ios-executor/executor`。如果执行器已放在 `build/executor`，可省去 `--executor` 参数。第一条命令会联网补齐依赖源码。若准备 pnpm 时已用同一份工作台运行过这条命令，可去掉 `--fetch` 离线核对。声明和 IPA 请各用一个新目录。

```sh
python3 runtime/release/dependencies.py build/sources --web build/app/Web --fetch &&
python3 runtime/release/notices.py build/sources --inputs build/inputs \
  --web build/app/Web --out build/dev-notices
```

确认声明生成成功。[从源码签名](../ios/HarnessApp/README.md#签名并安装到-ipad)时可直接使用上述声明目录。制作未签名包时继续执行以下两条命令。

```sh
python3 runtime/app/build.py --sdk iphoneos --executor build/ios-executor/executor \
  --web build/app/Web --inputs build/guest --notices build/dev-notices \
  --output build/dev-ipa --unsigned-ipa &&
python3 runtime/release/audit.py build/dev-ipa/DeepSeekHarness-1.1.0-unsigned.ipa \
  --web build/app/Web --inputs build/guest --notices build/dev-notices --linux-inputs build/inputs
```

核对最后一条命令返回的 `unsigned` 为 `true`，且 `ipaSha256` 与 `build/dev-ipa/build-safe.json` 中的值相同。**本包仅供本机验证。** 本地构建的文件名和构建号 5 与公开 Beta 4 相同，生成物的摘要可能不同。重签本地包时使用本次检出的 `runtime/release/sign.py`，将本次核对的 `ipaSha256` 传给 `--sha256`。签名参数和个人包只留在本机。重建公开包请用 [公开版本重建说明](release/README.md#重建未签名包)。

## 验证

```sh
make check
HARNESS_TEST_MODULES="$PWD/build/test-dependencies/harness/node_modules" make test
HARNESS_LIVE_REGISTRY=1 node --test runtime/app/test_pnpm.mjs
```

最后一条是可选联网测试，检查五个固定版本插件的安装或拒绝结果。它只检验包管理行为。只读服务需另用[预览与热更新测试](../docs/development.md#预览和离线重装)验证。公开版本的真机记录见[发布验收](../docs/validation/native-startup-ipa.md)。
