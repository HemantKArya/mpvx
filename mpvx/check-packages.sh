#!/bin/bash
# Validate the downloaded Actions artifacts before wrapping them for release.
set -euo pipefail
cd "${1:?expected artifact directory}"
require_files() {
    local file
    for file in "$@"; do
        [[ -s "$file" && -f "$file" ]] || { echo "Missing or empty: $file" >&2; exit 1; }
    done
}
for target in win64 winarm64; do
    for variant in gpl lgpl; do
        base=mpvx-$target-$variant
        require_files "$base-cli"/mpv.{exe,com} "$base-sdk"/{libmpv-2.dll,mpv.lib,mpv.def,include/mpv/client.h,include/mpv/preview.h}
    done
done
for suffix in '' -arm64; do
    base=mpvx-linux$suffix
    require_files "$base-cli"/*.tar.gz "$base-sdk"/*.tar.gz "$base-appimage"/*.AppImage
    tar tzf "$base-sdk"/*.tar.gz | grep -Ex 'sdk/lib/libmpv\.so\.2'
done
for target in aarch64-linux-android armv7-linux-androideabi i686-linux-android x86_64-linux-android \
              aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios; do
    archive=mpvx-$target/mpvx-$target.tar.gz
    require_files "$archive"
    listing=$(tar tzf "$archive")
    grep -Fx 'sdk/include/mpv/client.h' <<<"$listing"
    case "$target" in
        *android*)
            libs=$(grep -E '^sdk/jniLibs/[^/]+/[^/]+\.so$' <<<"$listing")
            [[ "$libs" =~ ^sdk/jniLibs/[^/]+/libmpv\.so$ ]] || { echo "Unexpected JNI layout: $libs" >&2; exit 1; }
            ;;
        *) grep -Fx 'sdk/libmpvx.a' <<<"$listing" ;;
    esac
done
require_files mpvx-macos-15/{cli,sdk}.tar.gz mpvx-ios-frameworks/mpvx-ios.zip
unzip -tq mpvx-ios-frameworks/mpvx-ios.zip
