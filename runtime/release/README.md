# DeepSeek Harness 1.1.0 的安装、重建与分发

**请按版本配对。** 公开 Beta 3 和本地开发版同为 1.1.0 (4)，文件名也相同。[工作台适配](../../docs/design/distribution-components.md)和校验规则已经变化。选择一个来源，在新目录中只放同一批次的文件。

## 本地开发包

本轮[开发版验证](../../docs/validation/parallel-optimization.md#构建与分发核对)使用本地未签名 IPA。本次交付的应用源码为 `8235e8d`，配套项目归档还含验收用例和后续说明。早期中间包 `79c0307` 未包含后续侧栏和短消息布局修复。文件名相同，请按核对记录中的 SHA-256 区分。三个文件应来自同一次本地导出。

**解包成功不能证明版本配对正确。** 两版的 `sign.py` 相同，工作台清单检查在它调用的 `runtime/app/build.py`。开发版工具会拒绝 Beta 3 的工作台清单。旧工具在提供开发包自身的正确摘要时仍能解开开发包。请保留完整源码目录，使用同一批次的工具和 IPA。离线声明的发行链接仍指向 Beta 3。

- `DeepSeekHarness-1.1.0-unsigned.ipa`
- `DeepSeekHarness-1.1.0-project.tar.gz`
- `SHA256SUMS`

在这个目录运行 `shasum -a 256 -c SHA256SUMS`。确认项目包和 IPA 均为 `OK` 后，直接按[签名和安装](#签名和安装)使用解包得到的工具。并排测试请使用单独的 Bundle ID，保留已有应用。自行制作新 IPA 请看[开发版打包步骤](../README.md#开发版未签名-ipa)。

## 公开的 Beta 3

使用 [v1.1.0-beta.3 的源码和资产](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.3)。校验通过后，公开版命令从该标签的仓库根目录运行。此社区版本面向 arm64 iPad，部署目标为 iPadOS 16.0。发布的是未签名开发包。签名和开发账户的要求见 [Apple 开发设备安装文档](https://developer.apple.com/documentation/xcode/distributing-apps-to-your-development-devices)。

本版构建号为 `4`。Beta 1、Beta 2 和 Beta 3 的下载文件同名，安装时请在新目录中使用同一发布页提供的安装包、源码和校验和。自签脚本会核对构建号。

## 校验安装文件

从[同一发布页](https://github.com/lvivvde/deepseek-harness-ipad/releases/tag/v1.1.0-beta.3)下载 `DeepSeekHarness-1.1.0-unsigned.ipa`、`DeepSeekHarness-1.1.0-project.tar.gz` 和 `SHA256SUMS`。核对下载来源、标签和发布页的摘要。在存放这三个文件的新目录里执行以下命令。它只读取这两个指定文件的摘要，不要求下载其余归档。

```sh
(
  for file in DeepSeekHarness-1.1.0-project.tar.gz DeepSeekHarness-1.1.0-unsigned.ipa; do
    actual=$(shasum -a 256 "$file") || exit 1
    expected=$(awk -v file="$file" '$2 == file {print $1}' SHA256SUMS) || exit 1
    [ "${actual%% *}" = "$expected" ] || { echo "$file 校验失败"; exit 1; }
    echo "$file OK"
  done
)
```

两项都显示 `OK` 后再解包。若有文件缺失或校验失败，请重新核对下载的版本，先不要运行签名工具。

## 签名和安装

只安装现成包时，准备 Mac、完整 Xcode、Python 3.11+、自己的 Apple 开发团队和已配对的 iPad。先在 Xcode 的 Accounts 中登录，按 Xcode 的设备提示准备开发环境。无需编译 Linux、下载四个依赖归档或安装 Node。

1. 按上文的[本地开发包](#本地开发包)或[公开版校验步骤](#校验安装文件)核对两个文件。解开项目源码包，进入 `DeepSeekHarness-1.1.0/`。运行 `mkdir -p build/downloads`，把 IPA 和 `SHA256SUMS` 放入该目录。
2. 在忽略的 `build/my-signing.json` 写入自己的团队 ID 与唯一 Bundle ID。这个文件只留在本地。使用仅有基本开发权限的普通 iOS App ID，不要共用其他 App 的标识。并排测试时选择设备上尚未使用的 Bundle ID。仅在计划更新现有应用时才沿用原签名身份和 Bundle ID。
3. 执行下列命令。签名工具先检查包的摘要、目录、架构、版本和三份框架，再用临时的最小 Xcode 工程获取本团队的开发签名。Xcode 的自动签名可能需要联系 Apple，登记所选的 App ID 或更新开发描述文件。签名后工具会重新解包，严格复核签名。它不运行 IPA 中的程序。

```json
{"DEVELOPMENT_TEAM":"YOUR_TEAM_ID","PRODUCT_BUNDLE_IDENTIFIER":"com.example.my-ipad-harness"}
```

```sh
harness_signed_dir=
ipa=DeepSeekHarness-1.1.0-unsigned.ipa
expected=$(awk -v file="$ipa" '$2 == file {print $1}' build/downloads/SHA256SUMS) &&
  harness_run=$(mktemp -d build/personal.XXXXXXXX) &&
  python3 runtime/release/sign.py "build/downloads/$ipa" --sha256 "$expected" \
    --signing-file build/my-signing.json --output "$harness_run/out" &&
  harness_signed_dir="$harness_run/out"
```

## 核对签名输出并安装

重签现成包或[从源码签名](../../ios/HarnessApp/README.md#签名并安装到-ipad)后，留在同一终端、同一个项目根目录。上一步失败时停止，修复后从签名那一步重新开始。不要从旧目录复制应用或收据。

```sh
printf '%s\n' "${harness_signed_dir:?请先完成本次签名}"
xcrun devicectl list devices
```

确认上面输出的是本次目录。核对 `build/my-signing.json` 中的 Bundle ID 和目标设备。**相同标识可能更新设备上已有的 App。** 并排测试前先用 `xcrun devicectl device info apps --device "你的设备标识"` 确认新标识没有被使用。下方检查能发现构建失败或签名标识不一致，无法判断你是否打算更新已有安装。确认后将设备标识替换为自己的值。

```sh
(
  out=${harness_signed_dir:?请先完成本次签名}
  app="$out/derived/Build/Products/Release-iphoneos/DeepSeekHarness.app"
  python3 - "$out" "$app" <<'PY' || exit 1
import json, plistlib, sys
from pathlib import Path

out, app = map(Path, sys.argv[1:])
receipt = json.loads((out / "build-safe.json").read_bytes())
target = json.loads(Path("build/my-signing.json").read_bytes())["PRODUCT_BUNDLE_IDENTIFIER"]
info = plistlib.loads((app / "Info.plist").read_bytes())
if not (target and receipt["completed"] is True and receipt["signed"] is True
        and receipt["platform"] == "iphoneos"
        and receipt["bundleId"] == info["CFBundleIdentifier"] == target):
    sys.exit("本次签名未完成或应用标识不一致，已停止")
PY
  codesign --verify --deep --strict "$app" || exit 1
  xcrun devicectl device install app --device "你的设备标识" "$app"
)
```

本次输出目录下的 `DeepSeekHarness.ipa` 只用于自己的设备。它含开发者身份与设备信息，切勿上传。重签工具检查明确的 App ID、有效期和开发权限，拒绝通配或额外权限。描述文件的含义见 [Apple TN3125](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles)。若自动签名无法创建描述文件，可在 Xcode 用相同团队和 Bundle ID 构建一个普通 iOS 工程，以取得描述文件。不要安装这个示例应用。个人团队的有效期和数量限制见 [Apple 的账户说明](https://developer.apple.com/help/account/basics/about-your-developer-account)。

## 对应源码和清单

本节及后续重建说明适用于公开发行材料。同一 Release 提供本项目源码、构建和安装脚本、以下四份 tar、`sources.json`、`THIRD_PARTY_NOTICES.txt` 和 `SHA256SUMS`。名称前缀为 `DeepSeekHarness-1.1.0-`。项目源码也可从 GitHub 对应标签获取。

| 归档后缀 | 内容 |
| --- | --- |
| `project.tar.gz` | 标签对应的项目源码，包括 Swift、原生 Git 移植、Worker 适配、guest agent、锁文件、重建与自签脚本 |
| `sources-debian.tar` | 136 个 Debian 二进制包对应的 92 个准确版本的源码包及补丁，含 InRelease、Sources.xz、Alpine 与 Node 来源索引 |
| `sources-linux.tar` | Linux 6.18、6.18.52 补丁、Alpine APKBUILD 及配置与补丁、Node 24.21.0 源码、pnpm 11.28.4 的发布包 |
| `sources-executor.tar` | QEMU 10.0.12-utm、GLib 2.83.0、libslirp 4.9.1、libfdt、libucontext、PCRE2、proxy-libintl 和构建依赖 |
| `sources-web.tar` | 官方 Harness 0.2.0-rc.2 的上游源码、Git 2.54.0、所选 npm 归档与补充声明 |

把同一发布页的全部资产放到 `build/downloads/`，确保 `build/sources` 尚不存在。先核对整份清单及四个归档名，再按指定文件名解包。任何一步失败都应停止。如果解包中途失败，先核对已生成的文件，下次使用新的构建目录。

```sh
(
  set -e
  cd build/downloads
  if [ -e ../sources ] || [ -L ../sources ]; then
    echo "build/sources 已存在，请先核对已有文件" >&2
    exit 1
  fi
  shasum -a 256 -c SHA256SUMS
  for part in debian linux executor web; do
    name="DeepSeekHarness-1.1.0-sources-$part.tar"
    awk -v file="$name" '$2 == file {n++} END {exit (n != 1)}' SHA256SUMS
  done
  for part in debian linux executor web; do
    tar -xf "DeepSeekHarness-1.1.0-sources-$part.tar" -C ..
  done
)
```

`sources.json` 按归档逐项列出原始文件相对 `build/sources/` 的路径、来源 URL 和摘要。64 位十六进制使用 SHA-256，128 位使用 SHA-512。直接解出的 npm 包保留各自发布时的内容，部分含生成代码。工具和传递依赖会保守地多列。包中列出不意味着该包的全部功能在 iPad 上运行。未附带 Apple SDK、签名私钥、个人描述文件或设备标识。

## 重建未签名包

**先在 Mac 上准备 Beta 3 的输入。** 按[该标签的运行时文档](https://github.com/lvivvde/deepseek-harness-ipad/blob/v1.1.0-beta.3/runtime/README.md)中「准备网页和测试依赖」的步骤准备两个 npm 目录并运行 `make web`。默认构建需要联网获取两个锁文件固定的 npm 输入和 140 项 guest 原始输入。用以下命令核对解开的源码归档。没有本地归档时，在命令末尾加 `--fetch` 从 HTTPS 上游填充缺失文件。校验失败时先停止。

```sh
python3 runtime/release/dependencies.py build/sources --web build/app/Web
```

**再构建 Linux 系统盘。** 将核对过的 `build/sources/cache/pnpm.tgz` 复制到 Linux 上同一标签项目的相同相对路径。按上述文档中「构建 Linux」的步骤准备 `build/inputs` 并生成 `build/guest`。将这两个目录带回 Mac 项目。系统盘以只读方式启动。

**最后在 Mac 上编译执行器、生成开源声明。** 执行器需要新建输出目录。生成声明时使用上一步带回的原始输入。

```sh
bash runtime/release/build-executor.sh build/sources/cache build/ios-executor 6 &&
python3 runtime/release/notices.py build/sources --inputs build/inputs \
  --web build/app/Web --out build/Notices
```

上述步骤均成功后，执行未签名构建和核对。若要从源码直接签名，改用下方的说明。

```sh
python3 runtime/app/build.py --sdk iphoneos --executor build/ios-executor/executor \
  --inputs build/guest --web build/app/Web --notices build/Notices \
  --output build/public --unsigned-ipa &&
python3 runtime/release/audit.py build/public/DeepSeekHarness-1.1.0-unsigned.ipa \
  --web build/app/Web --inputs build/guest --notices build/Notices --linux-inputs build/inputs
```

这里的 `build/guest`、`build/ios-executor`、`build/Notices` 都用新目录。重建会得到功能相同的签名前工程。编译器 UUID、ext4 元数据、cpio 时间戳以及上游工具差异会影响最终哈希。请勿拿发布摘要校验自行修改过的构建。要直接签名，请在 `notices.py` 成功后改走[源码签名](../../ios/HarnessApp/README.md#签名并安装到-ipad)，把 `--notices build/Notices` 加在 `--signing-file` 前。保持同一版本的源码和输入。直接签名不生成 `build/public` 的未签名包，跳过上方的未签名构建及 `audit.py`。

## 修改、重新链接与安装

- Swift 和原生 Git 移植位于 `ios/HarnessApp` 和 `runtime/native-git`。改写前端、Worker 和插件的步骤位于 `runtime/app/prepare.mjs`。网页收据列出本版对上游包副本的适配。重新运行 `make web` 及 App 构建即可应用变更。
- 执行器按 `executor-sources.json` 校验上游输入。`build-executor.sh`、`compile-libs.sh`、`compile-qemu.sh`、`stage_executor.py` 是完整的解包、编译、链接及框架封装步骤。要修改库，可在解包后、编译前加入自己的补丁。重新运行全部步骤以重新链接静态库并更新 `frameworks.json`。本版只编译 aarch64 解释执行、9P、slirp 等所需功能，不包含 UTM App、图形栈或其预编译 sysroot。
- Debian 源码按 `.dsc` 和关联源文件提供。可用 `dpkg-source -x` 展开，在对应的 arm64 trixie 环境安装 Build-Depends 后用 `dpkg-buildpackage -b -us -uc` 重建。内核按归档内 Alpine `APKBUILD`、补丁和 virt aarch64 配置重建，Node 按所附上游源码的 `BUILDING.md` 构建。替换相应输入并更新 `runtime/inputs.lock.json` 中实际版本与摘要，再生成同一套 guest。修改 `guest-agent` 后也要重建启动文件。发行核查脚本内的来源和摘要与本标签绑定，修改版要按自己的输入更新清单和声明。
- 最后重新构建 App，用自己的签名安装。所有校验脚本及其输入均可修改，不需要原作者的签名私钥或远程启动授权。支持修改、重新链接以及为调试修改所需的逆向工程。请在单独的 Bundle ID 测试修改版，以保护已有数据。

## 许可证和发布核验

项目自有部分使用 MIT。QEMU 及含其代码的组合可执行程序按 [GPLv2](https://www.qemu.org/license-gpl-2/) 分发。组件分别保留自己的许可，见 App 的「运行状态 → 关于本版本 → 开源许可」和 `THIRD_PARTY_NOTICES.txt`，包括 [QEMU 说明](https://www.qemu.org/docs/master/about/license.html)、[LGPL-2.1](https://spdx.org/licenses/LGPL-2.1-or-later.html)、[GPLv3](https://spdx.org/licenses/GPL-3.0-only.html) 和 [Harness 上游 MIT](https://github.com/deepseek-ai/deepseek-harness/blob/639ed015397290b3745d163aafe02ffee4aa3f84/LICENSE)。无担保。这里记录工程核查结果，未取得本版独立法律意见。

发布维护者可运行 `python3 runtime/release/source_kit.py build/sources --web build/app/Web --out build/kit`，只归档固定清单中的文件并逐项重读。正式上传前应对未签名 IPA 执行上面的 `audit.py` 并加 `--private-profile`，仅在本地匹配个人标识，复核程序、开源声明、VFS、系统盘和启动文件。只将未签名 IPA、对应源码、说明、声明与校验和置于同一 Release。不要上传整个构建目录。

仓库提交并复查后，可以用同一脚本组装待上传目录。它要求工作树清洁、版本与构建收据一致、个人信息核查通过，并对清单之外的文件报错。这里的开发描述文件只用于本地比对。脚本不执行网络发布。下例从同一终端本次签名的输出目录读取描述文件。

```sh
python3 runtime/release/release_files.py \
  --binary build/public --sources build/sources --web build/app/Web \
  --inputs build/guest --notices build/Notices --linux-inputs build/inputs \
  --private-profile "${harness_signed_dir:?请先完成本次签名}/derived/Build/Products/Release-iphoneos/DeepSeekHarness.app/embedded.mobileprovision" \
  --out build/distribution &&
(cd build/distribution && shasum -a 256 -c SHA256SUMS)
```
