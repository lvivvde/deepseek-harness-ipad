.PHONY: help doctor check check-ipad dependencies test web app ipad

help:
	@echo "make doctor 检查本机 iPad 开发环境"
	@echo "make check  检查脚本语法和 Git 空白错误"
	@echo "make check-ipad  使用 iOS 模拟器 SDK 检查原生界面和 UI 测试源码，无需签名"
	@echo "make dependencies  从锁文件安装工作台和 Worker 依赖"
	@echo "make test   运行全部无需设备的测试（Swift、Worker 桥接、原生 Git、构建闸门、镜像构建）"
	@echo "make web    从固定官方包生成 App 网页根目录（输出在 build/app）"
	@echo "make app    生成独立工程并构建未签名的 macOS App（先运行 make web）"
	@echo "make ipad   构建嵌入已核验 QEMU 执行器的 iPad App（签名用私有 --signing-file）"

doctor:
	@bash scripts/doctor.sh

check:
	@bash -n scripts/doctor.sh
	@bash -n scripts/check-ipad.sh
	@python3 -c "import ast; from pathlib import Path; [ast.parse(p.read_text()) for p in Path('runtime').glob('*.py')]"
	@python3 -c "import ast; from pathlib import Path; [ast.parse(p.read_text()) for p in Path('runtime/app').glob('*.py')]"
	@python3 -c "import ast; from pathlib import Path; [ast.parse(p.read_text()) for p in Path('runtime/release').glob('*.py')]"
	@for f in runtime/release/*.sh; do bash -n $$f || exit 1; done
	@node --check runtime/app/worker-bridge.js
	@node --check runtime/app/session-recovery.js
	@node --check runtime/app/connector.js
	@for f in runtime/native-git/*.js runtime/guest-agent/agent.cjs; do node --check $$f || exit 1; done
	@bash -n runtime/guest/init runtime/guest/harness-init runtime/guest/default.script runtime/guest-agent/init.sh
	@git diff --check
	@git diff --cached --check

check-ipad:
	@bash scripts/check-ipad.sh

dependencies:
	@mkdir -p build/test-dependencies/harness build/worker-dependencies
	@cp runtime/harness-package.json build/test-dependencies/harness/package.json
	@cp runtime/harness-package-lock.json build/test-dependencies/harness/package-lock.json
	@cp runtime/worker-dependencies/package.json runtime/worker-dependencies/package-lock.json build/worker-dependencies/
	@npm ci --ignore-scripts --no-audit --no-fund --prefix build/test-dependencies/harness
	@npm ci --ignore-scripts --no-audit --no-fund --prefix build/worker-dependencies

test: export HARNESS_TEST_MODULES ?= $(CURDIR)/build/test-dependencies/harness/node_modules
test:
	@test -f build/app/Web/vfs-image.tar.gz && \
		test -f build/worker-dependencies/node_modules/@deepseek-ai/dsh-experimental-webworker-runtime/lib/worker.js && \
		test -f "$(HARNESS_TEST_MODULES)/@deepseek-ai/dsh-workspace/lib/index.js" || \
		{ echo '请先运行 make dependencies 和 make web' >&2; exit 1; }
	@swift test --package-path ios/HarnessApp
	@swift build --package-path ios/HarnessApp --product home-recovery-probe
	@node --test runtime/app/test_recovery.mjs
	@node --test runtime/app/test_bridge.mjs
	@node --test runtime/app/test_startup.mjs
	@node --test runtime/app/test_pnpm.mjs
	@node --test runtime/native-git/test_native_git.mjs
	@python3 -m unittest discover -s runtime/app -p test_build.py
	@python3 -m unittest discover -s runtime/tests
	@python3 -m unittest discover -s runtime/release

web:
	@node runtime/app/prepare.mjs

app:
	@python3 runtime/app/build.py

ipad:
	@python3 runtime/app/build.py --sdk iphoneos
