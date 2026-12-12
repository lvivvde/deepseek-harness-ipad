#!/bin/bash
# Build an arm64 iOS interpreter from pinned source, with no need for the UTM CI sysroot.
# Use a new work directory and already verified local archives. No network during configure.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
src="$(cd "$1" && pwd -P)"
python3 "$here/executor_sources.py" "$src"
mkdir "$2"
cd "$2"
base="$PWD"
case "$base" in *" "*) echo 'Use a build path without spaces.' >&2; exit 1;; esac
jobs="${3:-6}"
unpack() {
    mkdir -p "$2"
    tar -xf "$src/$1" --strip-components=1 -C "$2"
}
unpack pkg-config-0.29.2.tar.gz pkg-config
unpack libffi-3.5.0.tar.gz libffi
unpack glib-2.83.0.tar.xz glib
unpack proxy-libintl.tar.gz glib/subprojects/proxy-libintl
mkdir -p glib/subprojects/packagecache
cp "$src/pcre2-10.44.tar.bz2" "$src/pcre2_10.44-2_patch.zip" glib/subprojects/packagecache/
unpack libslirp-v4.9.1.tar.gz slirp
unpack qemu-10.0.12-utm.tar.xz qemu
unpack dtc.tar.gz qemu/subprojects/dtc
unpack libucontext.tar.gz qemu/subprojects/libucontext

python3 -m venv host
host/bin/python -m pip install --no-index qemu/python/wheels/meson-*.whl
(
    cd pkg-config
    CFLAGS="-Wno-error=int-conversion" ./configure --prefix="$base/host" --with-internal-glib
    make -j "$jobs"
    make install
)
sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
target="-target arm64-apple-ios16.0 -isysroot $sdk -ffile-prefix-map=$base=/build"
# Meson configures GObject even though only GLib itself is built. libffi is a
# configure-time dependency and is never copied to the payload.
(
    cd libffi
    CC="$(xcrun --sdk iphoneos --find clang)" CFLAGS="$target -O2" LDFLAGS="$target" \
        ./configure --host=aarch64-apple-darwin --disable-shared --prefix="$base/build-only"
    make -j "$jobs"
    make install
)
bash "$here/compile-libs.sh" "$jobs"
bash "$here/compile-qemu.sh" "$jobs"
python3 "$here/stage_executor.py" "$base"
