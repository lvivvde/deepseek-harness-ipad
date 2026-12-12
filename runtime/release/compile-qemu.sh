#!/bin/bash
set -euo pipefail
base="$PWD"
jobs="$1"
prefix="$base/libs"
src="$base/qemu"
mkdir -p "$base/qemu-obj"
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="$PKG_CONFIG_PATH"
export PKG_CONFIG="$base/host/bin/pkg-config"
export SDKROOT="$(xcrun --sdk iphoneos --show-sdk-path)"
export CC="$(xcrun --sdk iphoneos --find clang)"
export OBJC="$CC"
export CXX="$(xcrun --sdk iphoneos --find clang++)"
export AR="$(xcrun --sdk iphoneos --find ar)"
export STRIP="$(xcrun --sdk iphoneos --find strip)"
flags="-arch arm64 -isysroot $SDKROOT -target arm64-apple-ios16.0 -ffile-prefix-map=$base=/build"
export CFLAGS="$flags -I$prefix/include"
export CXXFLAGS="$CFLAGS" OBJCFLAGS="$CFLAGS" CPPFLAGS="$CFLAGS"
export LDFLAGS="$flags -L$prefix/lib"
unset SDKROOT
printf '[properties]\nneeds_exe_wrapper = true\nhas_function_pipe2 = false\nhas_function_dup3 = false\n' > "$src/configs/meson/darwin.txt"
cd "$base/qemu-obj"
"$src/configure" --prefix=/usr/local --host=aarch64-apple-darwin --cross-prefix="" --cpu=aarch64 \
 --disable-download --disable-debug-info --disable-werror --without-default-features --target-list=aarch64-softmmu \
 --enable-shared-lib --enable-tcg --enable-tcg-threaded-interpreter --enable-ucontext --with-coroutine=libucontext \
 --enable-virtfs --enable-slirp --enable-fdt=internal --disable-slirp-smbd --disable-hvf --disable-cocoa --disable-sdl \
 --extra-cflags=-Wno-unused-command-line-argument --extra-ldflags=-Wl,-no_deduplicate \
 --extra-ldflags=-Wl,-random_uuid --extra-ldflags=-Wl,-no_compact_unwind
ninja -j "$jobs" libqemu-aarch64-softmmu.dylib
