#!/usr/bin/env bash
# Run from a clean checkout on Linux (Android) or macOS (iOS).
set -euo pipefail
root=$PWD
target=${1:?Rust target triple}
work=${RUNNER_TEMP:-/tmp}/mpvx-$target
p=$work/prefix
mkdir -p "$p/lib/pkgconfig"
cd "$work"
export PKG_CONFIG_LIBDIR=$p/lib/pkgconfig PKG_CONFIG_PATH=
export CFLAGS="-O2 -fPIC" CXXFLAGS="-O2 -fPIC"
cpu=${target%%-*}
arch=$cpu
apple_binaries=
apple_properties=
cross=(--buildtype=release --prefer-static)
case $cpu in
    armv7) cpu=arm; arch=arm ;;
    i686) cpu=x86; arch=x86 ;;
esac
case $target in
    *android*)
        system=android
        export PATH="${ANDROID_NDK_HOME:?}/toolchains/llvm/prebuilt/linux-x86_64/bin:$PATH"
        host=${target/armv7/arm}
        export CC=${target/armv7/armv7a}24-clang CXX=${target/armv7/armv7a}24-clang++
        export AR=llvm-ar RANLIB=llvm-ranlib STRIP=llvm-strip NM=llvm-nm
        extra=(--enable-jni --enable-mediacodec --enable-openssl --enable-version3)
        # 32-bit FFmpeg x86 assembly has absolute relocations in shared Android builds.
        if [[ $cpu = x86 ]]; then extra+=(--disable-asm); fi
        case $target in
            aarch64*) abi=arm64-v8a ;;
            armv7*) abi=armeabi-v7a ;;
            i686*) abi=x86 ;;
            x86_64*) abi=x86_64 ;;
        esac
        ;;
    *apple-ios*)
        system=darwin
        host=$cpu-apple-darwin
        sdk=iphonesimulator
        min=-mios-simulator-version-min=15.0
        if [[ $target = aarch64-apple-ios ]]; then sdk=iphoneos; min=-miphoneos-version-min=15.0; fi
        iosarch=${cpu/aarch64/arm64}
        export SDKROOT=$(xcrun --sdk "$sdk" --show-sdk-path)
        # FriBidi's table generators and FFmpeg's bin2c run on macOS.
        macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
        macos_clang=$(xcrun --sdk macosx --find clang)
        printf '#!/bin/sh\nexec "%s" -isysroot "%s" "$@"\n' "$macos_clang" "$macos_sdk" > "$work/host-clang"
        chmod +x "$work/host-clang"
        cat > native.ini <<NATIVE
[binaries]
c = '$work/host-clang'
NATIVE
        cross+=(--native-file="$work/native.ini")
        for bin in clang clang++; do
            printf '#!/bin/sh\nexec xcrun --sdk %s %s -arch %s %s -isysroot "%s" "$@"\n' "$sdk" "$bin" "$iosarch" "$min" "$SDKROOT" > "$work/$bin"
            chmod +x "$work/$bin"
        done
        export CC=$work/clang CXX=$work/clang++ AR=ar RANLIB=ranlib STRIP=strip NM=nm
        apple_binaries="objc = '$CC'"
        apple_properties="mpvx_ios = true"
        extra=(--enable-securetransport --enable-videotoolbox --disable-audiotoolbox
               --sysroot="$SDKROOT" --host-cc="$work/host-clang")
        ;;
    *) exit 2 ;;
esac
cat > cross.ini <<CROSS
[binaries]
c = '$CC'
cpp = '$CXX'
ar = '$AR'
strip = '$STRIP'
pkg-config = 'pkg-config'
$apple_binaries
[host_machine]
system = '$system'
cpu_family = '$cpu'
cpu = '$cpu'
endian = 'little'
[properties]
needs_exe_wrapper = true
$apple_properties
CROSS
cross+=(--cross-file="$work/cross.ini")
fetch() {
    local name=$1 url archive=$1.tar checksum retries=4 timeout=90 verified=no
    shift
    [[ ! -d $name ]] || return 0
    checksum=$(awk -v archive="$archive" '$2 == archive { print $1 }' "$root/mpvx/mobile.sha256")
    if [[ -z $checksum ]]; then
        echo "No pinned SHA-256 for $archive" >&2
        return 1
    fi
    if [[ ! -f $archive ]] || ! printf '%s  %s\n' "$checksum" "$archive" | shasum -a 256 -c -; then
        # Switch mirrors promptly on an outage. Keep retries for single origins.
        if (( $# > 1 )); then retries=0; timeout=30; fi
        for url in "$@"; do
            echo "Downloading $name from $url"
            if curl --retry "$retries" --retry-all-errors --retry-max-time 180 \
                    --connect-timeout 15 --max-time "$timeout" --proto '=https' \
                    -fLsS "$url" -o "$archive.part" &&
               printf '%s  %s\n' "$checksum" "$archive.part" | shasum -a 256 -c -; then
                mv "$archive.part" "$archive"
                verified=yes
                break
            fi
            rm -f "$archive.part"
            echo "Failed to fetch verified $name from $url" >&2
        done
        if [[ $verified != yes ]]; then
            echo "No verified source available for $name" >&2
            return 1
        fi
    fi
    mkdir "$name"
    tar xf "$archive" --strip-components=1 -C "$name"
}
build_dep() {
    local src=$1
    shift
    meson setup "$src-build" "$src" "${cross[@]}" --prefix="$p" --libdir=lib --default-library=static "$@"
    ninja -C "$src-build" -j4 install
}
fetch freetype \
    https://distfiles.macports.org/freetype/freetype-2.13.3.tar.xz \
    https://sources.buildroot.net/freetype/freetype-2.13.3.tar.xz \
    https://download-mirror.savannah.gnu.org/releases/freetype/freetype-2.13.3.tar.xz \
    https://downloads.sourceforge.net/project/freetype/freetype2/2.13.3/freetype-2.13.3.tar.xz
fetch fribidi https://github.com/fribidi/fribidi/releases/download/v1.0.16/fribidi-1.0.16.tar.xz
fetch harfbuzz https://github.com/harfbuzz/harfbuzz/releases/download/10.4.0/harfbuzz-10.4.0.tar.xz
fetch libass https://github.com/libass/libass/releases/download/0.17.3/libass-0.17.3.tar.xz
build_dep freetype -Dharfbuzz=disabled -Dbrotli=disabled -Dbzip2=disabled -Dpng=disabled -Dzlib=internal
build_dep fribidi -Ddocs=false -Dtests=false -Dbin=false
build_dep harfbuzz -Dtests=disabled -Dutilities=disabled -Dglib=disabled -Dfreetype=enabled
ass_args=(-Drequire-system-font-provider=false -Dfontconfig=disabled)
if [[ $cpu == x86* && $system == android ]]; then ass_args+=(-Dasm=disabled); fi
build_dep libass "${ass_args[@]}"
if [[ ! -d pl ]]; then
    git clone --filter=blob:none https://github.com/haasn/libplacebo.git pl
    git -C pl checkout ac109d5af25577ad7deaab275ca7db73962e3112
    git -C pl submodule update --init --recursive --depth 1
fi
build_dep pl -Ddemos=false -Dvulkan=disabled -Dopengl=enabled
fetch xml https://download.gnome.org/sources/libxml2/2.15/libxml2-2.15.2.tar.xz
(cd xml && ./configure --host="$host" --prefix="$p" --without-python --without-iconv --disable-shared --enable-static --without-programs && make -j4 install)
fetch tls https://github.com/openssl/openssl/releases/download/openssl-3.5.10/openssl-3.5.10.tar.gz
if [[ $system = android ]]; then
    export ANDROID_NDK_ROOT="$ANDROID_NDK_HOME"
    case $abi in
        arm64-v8a) ssl_target=android-arm64 ;;
        armeabi-v7a) ssl_target=android-arm ;;
        *) ssl_target=android-$abi ;;
    esac
    ssl_flags=(-D__ANDROID_API__=24)
    ca_path=--with-ca-path=/system/etc/security/cacerts
else
    ssl_target=iossimulator-$iosarch-xcrun
    if [[ $sdk == iphoneos ]]; then ssl_target=ios64-xcrun; fi
    ssl_flags=("$min")
    ca_path=--without-ca-path
fi
(cd tls && ./Configure "$ssl_target" "${ssl_flags[@]}" --prefix="$p" --libdir=lib \
    no-shared no-tests no-apps no-module no-legacy no-dso && make -j4 install_sw)
fetch nghttp3 https://github.com/ngtcp2/nghttp3/releases/download/v1.19.0/nghttp3-1.19.0.tar.xz
(cd nghttp3 && ./configure --host="$host" --prefix="$p" --disable-shared --enable-static \
    && make -C lib -j4 install)
fetch nghttp2 https://github.com/nghttp2/nghttp2/releases/download/v1.71.0/nghttp2-1.71.0.tar.xz
(cd nghttp2 && ./configure --host="$host" --prefix="$p" --enable-lib-only \
    --disable-shared --enable-static && make -C lib -j4 install)
fetch curl https://curl.se/download/curl-8.18.0.tar.xz
(cd curl && ./configure --host="$host" --prefix="$p" --disable-shared --enable-static \
    --with-openssl="$p" --with-openssl-quic --with-nghttp3="$p" --without-libpsl --without-brotli --without-zstd --without-libidn2 \
    --with-nghttp2="$p" --disable-ldap --disable-ldaps --disable-manual --without-ca-bundle \
    "$ca_path" && make -C lib -j4 install && make -C include install && cp libcurl.pc "$p/lib/pkgconfig/")
grep -q '^#define USE_NGHTTP2 1' curl/lib/curl_config.h
grep -q '^#define USE_OPENSSL_QUIC 1' curl/lib/curl_config.h
fetch ff https://github.com/FFmpeg/FFmpeg/archive/22b33bc19642b4bb46470fb06dd78706c07d8eb9.tar.gz
(cd ff && ./configure --prefix="$p" --target-os="$system" --arch="$arch" --enable-cross-compile \
    --cc="$CC" --cxx="$CXX" --ar="$AR" --nm="$NM" --strip="$STRIP" --ranlib="$RANLIB" \
    --pkg-config=pkg-config --pkg-config-flags=--static --enable-pic --enable-libxml2 "${extra[@]}" \
    --disable-programs --disable-doc --disable-debug --disable-encoders --disable-muxers \
    --enable-encoder=png,mjpeg --enable-muxer=image2 --extra-cflags="-I$p/include -fPIC" \
    --extra-ldflags="-L$p/lib" && make -j4 install)
cat >"$p/lib/pkgconfig/zlib.pc" <<ZLIB
Name: zlib
Description: System zlib from the target SDK
Version: $("$CC" -dM -E -include zlib.h - </dev/null | awk '$2=="ZLIB_VERSION" {gsub(/"/,"",$3);print $3}')
Libs: -lz
ZLIB
if [[ $system = darwin ]]; then
    fetch luajit https://codeload.github.com/LuaJIT/LuaJIT/tar.gz/b82d612fe6d4d9901e63cb9fb9d7ddd201b03180
    make -C luajit/src -j4 BUILDMODE=static TARGET_SYS=iOS \
        HOST_CC="$work/host-clang" STATIC_CC="$CC" TARGET_AR="$AR rc" \
        TARGET_CFLAGS=-fPIC XCFLAGS=-DLUAJIT_DISABLE_JIT libluajit.a
    mkdir -p "$p/include/luajit"
    cp luajit/src/{lua.h,lauxlib.h,lualib.h,luaconf.h,luajit.h} "$p/include/luajit/"
    cp luajit/src/libluajit.a "$p/lib/"
    cat >"$p/lib/pkgconfig/luajit.pc" <<LUAJIT
Name: LuaJIT
Description: LuaJIT interpreter for iOS
Version: 2.1.$(cat luajit/.relver)
Libs: -L$p/lib -lluajit
Cflags: -I$p/include/luajit
LUAJIT
fi

cd "$root"
args=(-Dmpvx=true -Dmpvx-target="$target" -Dlibcurl=enabled -Dlibmpv=true -Dcplayer=false)
out=$work/mpv-build
mkdir -p dist "$work/sdk/include/mpv"
cp include/mpv/*.h mpvx/preview.h "$work/sdk/include/mpv/"
cp LICENSE* Copyright mpvx/README.md mpvx/RELEASE.md "$work/sdk/"
cp -r mpvx/results "$work/sdk/"
if [[ $system = android ]]; then
    meson setup "$out" "${cross[@]}" "${args[@]}" -Dlua=disabled -Dc_link_args="-Wl,-z,max-page-size=16384 -Wl,--exclude-libs,ALL -lc++_static -lc++abi -lunwind -lz -llog"
    ninja -C "$out" -j4
    dest=$work/sdk/jniLibs/$abi
    mkdir -p "$dest"
    llvm-strip --strip-unneeded -o "$dest/libmpv.so" "$out/libmpv.so"
    llvm-nm --defined-only "$out/libmpv.so" | awk '$NF=="mpvx_wg_start" {found=1} END {exit !found}'
    llvm-readelf -d "$dest/libmpv.so" | awk '/NEEDED.*mpvxwg/ {exit 1}'
    llvm-readelf -l "$dest"/*.so | awk '$1=="LOAD" && $NF!="0x4000" && $NF!="0x10000" {exit 1}'
else
    meson setup "$out" "${cross[@]}" "${args[@]}" --default-library=static \
        -Dswift-build=disabled -Dcocoa=disabled -Dios-gl=enabled \
        -Daudiounit=enabled -Davfoundation=enabled -Dlua=luajit
    cp "$work/luajit/COPYRIGHT" "$work/sdk/LICENSE.LuaJIT"
    ninja -C "$out" -j4
    # Rust's sysroot objects contain native code and embedded LLVM IR. Strip
    # the IR before Xcode's libtool and nm read the archive.
    rust_host=$(rustc -vV | awk '$1 == "host:" {print $2}')
    rust_objcopy="$(rustc --print sysroot)/lib/rustlib/$rust_host/bin/llvm-objcopy"
    if [[ ! -x "$rust_objcopy" ]]; then
        echo "Install the Rust llvm-tools component with rustup component add llvm-tools" >&2
        exit 1
    fi
    "$rust_objcopy" --remove-section=__LLVM,__bitcode --remove-section=__LLVM,__cmdline \
        "$out/libmpvx_native.a" "$work/libmpvx_native.a"
    libtool -static -o "$work/sdk/libmpvx.a" "$out/libmpv.a" "$out/libmpvxwg.a" "$work/libmpvx_native.a" "$p"/lib/*.a
    # Check that the exported SDK contains the Go, Rust and libmpv entry points.
    xcrun nm -gU "$work/sdk/libmpvx.a" | awk '
        $NF == "_mpvx_wg_start" { tunnel = 1 }
        $NF == "_mpv_create" { player = 1 }
        $NF == "_mpvx_dot" { native = 1 }
        END { if (!tunnel || !player || !native) exit 1 }
    '
fi
tar czf "dist/mpvx-$target.tar.gz" -C "$work" sdk
