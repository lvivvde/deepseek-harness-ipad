# 运行时与构建输入

1.1.0 在 App 进程内运行无 JIT 的 arm64 QEMU。Linux 负责项目命令、Git 写操作和开发服务器。官方 Harness 运行在 WKWebView 里，启动、草稿和文件操作独立于 Linux。安装现成的未签名 IPA 可直接看[签名说明](release/README.md#签名和安装)。

## 准备网页和测试依赖

在仓库根目录操作。建议使用 Node 24 和 Python 3.11 以上版本。本次实测环境为 Node 24.20.0、Python 3.13.18、Xcode 27.3。`npm ci` 会按锁文件重建指定目录中的依赖。

```sh
mkdir -p build/test-dependencies/harness build/worker-dependencies
cp runtime/harness-package.json build/test-dependencies/harness/package.json
cp runtime/harness-package-lock.json build/test-dependencies/harness/package-lock.json
npm ci --ignore-scripts --prefix build/test-dependencies/harness
cp runtime/worker-dependencies/package.json runtime/worker-dependencies/package-lock.json build/worker-dependencies/
npm ci --ignore-scripts --prefix build/worker-dependencies
make web
```

`app/prepare.mjs` 运行官方 CLI 的配置导出，使用独立的临时 home。它生成 `build/app/Web`，保留完整官方前端、Worker、插件通道及原生 Git 脚本。`web-receipt.json` 列出所有改写和文件 SHA-256。修改过或掺有其他文件的旧输出目录会被拒绝，可另传 `--out build/another/Web`。

## 构建 Linux

`inputs.lock.json` 锁定 Debian 快照 `20261003T000000Z` 的 136 个软件包、Alpine 内核、modloop 和 Node 24.21.0。工作台已包含 Harness，系统盘只单独补入锁定的 pnpm 包，移除了旧的 `/opt/harness`。系统盘从 1,024 MiB 减到 512 MiB。

从 Beta 2 更新时需重新准备 Linux 输入、系统盘、启动文件和开源声明。新增的 `libc-bin` 与 `libc6` 版本一致，提供 `C.UTF-8` 字符数据。构建会检查 `/usr/lib/locale/C.utf8/LC_CTYPE`。在真机交互终端运行 `locale charmap` 应显示 `UTF-8`，再用拼音选字和退格验证行编辑。验收步骤见[键盘和中文输入法](../docs/validation/issue23-keyboard.md)。

在 Linux 的区分大小写文件系统中构建。需 Python 3.11+、ar、cpio、mke2fs、unsquashfs。下面以 Linux 也有本仓库副本为例，准备干净的 `build/system` 和 `build/guest` 输出路径。`build/sources/cache/pnpm.tgz` 可取自发行的 `sources-linux.tar`，或按[发布指南](release/README.md)重新下载。先取得固定的 guest 输入，已有校验过的文件可用 `--cache` 复用。

```sh
python3 runtime/prepare-inputs.py build/inputs
python3 runtime/build-runtime.py --inputs build/inputs --lock runtime/inputs.lock.json \
    --pnpm-archive build/sources/cache/pnpm.tgz --output build/system \
    --mke2fs /usr/sbin/mke2fs --unsquashfs /usr/bin/unsquashfs \
    --system-mib 512 --user-mib 8 --memory-mib 2048
python3 runtime/prepare-guest.py --runtime build/system \
    --modloop build/inputs/modloop-virt --out build/guest
/usr/sbin/e2fsck -fn build/guest/system.raw
```

把 `build/guest` 拷回 Mac 的同名目录。生成开源声明和审计时也需要原始 `build/inputs`。不同机器可从已核验缓存重新取得。保留收据，避免把整个 Linux 构建目录打包。

| 构建输入 | 进入 App 的内容 |
| --- | --- |
| `Image` | Alpine 6.18.52-0-virt 内核 |
| `system.raw` | 只读 ext4。Debian、Node、npm、pnpm、Git 等项目工具 |
| `initramfs.gz` | 校验并解压为 `initramfs.cpio`，包含 BusyBox、9P、overlay、virtio 模块和仓库里的 `guest-agent` |

`inputs.json` 记录文件及 agent 源码哈希。旧版自带 `token-private` 的输入会被拒绝，请重新制备。App 在每次进程启动时生成随机凭据，按 [Linux initramfs 规范](https://docs.kernel.org/driver-api/early-userspace/buffer-format.html)追加一个只供该次启动使用的 cpio 成员，启动后清理临时文件。IPA 没有静态通信密钥，也没有 `user.raw`。`guest/` 和 `--harness` 保留给旧构建与测试使用。

## 自建 iPad 执行器

在 Mac 上准备完整 Xcode、Python venv、make 和 Ninja。仓库路径不要含空格。若从发布包解出了 `build/sources/cache`，第一步不用传 `--fetch`。

```sh
python3 runtime/release/executor_sources.py build/sources/cache --fetch
bash runtime/release/build-executor.sh build/sources/cache build/ios-executor 6
python3 runtime/app/build.py --sdk iphoneos --executor build/ios-executor/executor
```

脚本从 10 个有 SHA-256 的源码输入构建三个框架。`build/ios-executor` 必须是新目录。`make ipad` 默认读取 `build/executor`，要用该快捷命令可把 `build/ios-executor/executor` 拷到尚不存在的 `build/executor`。发布版本不依赖 UTM CI 的预编译 sysroot。`prepare-executor.py` 用于复核历史构建，不用于打包本次发布。

## 验证

```sh
make check
HARNESS_TEST_MODULES="$PWD/build/test-dependencies/harness/node_modules" make test
HARNESS_LIVE_REGISTRY=1 node --test runtime/app/test_pnpm.mjs
```

最后一条是可选联网测试，检查五个固定版本插件的安装或拒绝结果。它只检验包管理行为。真机检查见[验收记录](../docs/validation/native-startup-ipa.md)。
