#!/bin/bash
# Run from the fresh source tree created by build-executor.sh.
set -euo pipefail
base="$PWD"
jobs="$1"
sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
pkg="$base/host/bin/pkg-config"
meson="$base/host/bin/meson"
prefix="$base/libs"
mkdir -p "$prefix/lib/pkgconfig"
export PKG_CONFIG_PATH="$base/build-only/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="$PKG_CONFIG_PATH"
cat > libs.cross <<END
[properties]
needs_exe_wrapper = true
has_function_pipe2 = false
has_function_dup3 = false
[built-in options]
c_args = ['-isysroot','$sdk','-target','arm64-apple-ios16.0','-ffile-prefix-map=$base=/build']
c_link_args = ['-isysroot','$sdk','-target','arm64-apple-ios16.0']
cpp_args = ['-isysroot','$sdk','-target','arm64-apple-ios16.0','-ffile-prefix-map=$base=/build']
cpp_link_args = ['-isysroot','$sdk','-target','arm64-apple-ios16.0']
objc_args = ['-isysroot','$sdk','-target','arm64-apple-ios16.0']
objc_link_args = ['-isysroot','$sdk','-target','arm64-apple-ios16.0']
[binaries]
c = 'clang'
cpp = 'clang++'
objc = 'clang'
ar = 'ar'
pkg-config = '$pkg'
[host_machine]
system = 'darwin'
cpu_family = 'aarch64'
cpu = 'arm64'
endian = 'little'
END
# A virtual installation prefix keeps build-machine paths out of the binary.
opts=(--cross-file "$base/libs.cross" --prefix /usr/local --libdir lib --wrap-mode=nodownload --buildtype=release)
"$meson" setup glib-obj glib "${opts[@]}" -Dtests=false -Dintrospection=disabled -Dnls=disabled \
    -Dlibmount=disabled -Ddtrace=disabled -Dpcre2:jit=disabled -Dproxy-libintl:default_library=static \
    -Dforce_fallback_for=libpcre2-8,intl
ninja -j "$jobs" -C glib-obj glib/libglib-2.0.0.dylib gmodule/gmodule-visibility.h
headers="$prefix/include/glib-2.0"
mkdir -p "$headers/glib/deprecated" "$headers/gmodule" "$prefix/lib/glib-2.0/include"
cp glib-obj/glib/libglib-2.0.0.dylib "$prefix/lib/"
ln -sf libglib-2.0.0.dylib "$prefix/lib/libglib-2.0.dylib"
cp glib-obj/glib/glibconfig.h "$prefix/lib/glib-2.0/include/"
cp glib/glib/*.h glib-obj/glib/*.h "$headers/glib/"
cp glib/glib/deprecated/*.h "$headers/glib/deprecated/"
cp glib/glib/glib.h glib/glib/glib-unix.h glib/gmodule/gmodule.h "$headers/"
cp glib-obj/gmodule/gmodule-visibility.h "$headers/gmodule/"
# The proxy implementation is linked statically into this shared GLib. Consumers
# must not look for an additional libintl dylib in the developer's search path.
for lib in glib-2.0 libpcre2-8; do
    sed -e "s|^prefix=.*|prefix=$prefix|" -e 's/ -lintl//g' "glib-obj/meson-private/$lib.pc" > "$prefix/lib/pkgconfig/$lib.pc"
done
export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig"
export PKG_CONFIG_PATH="$PKG_CONFIG_LIBDIR"
"$meson" setup slirp-obj slirp "${opts[@]}"
ninja -j "$jobs" -C slirp-obj libslirp.0.dylib
cp slirp-obj/libslirp.0.dylib "$prefix/lib/"
ln -sf libslirp.0.dylib "$prefix/lib/libslirp.dylib"
mkdir -p "$prefix/include/slirp"
cp slirp/src/libslirp.h slirp-obj/libslirp-version.h "$prefix/include/slirp/"
sed "s|^prefix=.*|prefix=$prefix|" slirp-obj/meson-private/slirp.pc > "$prefix/lib/pkgconfig/slirp.pc"
