#!/bin/bash
set -eu
mkdir -p dist/{cli/bin,sdk/include/mpv,sdk/lib}
cp build/mpv dist/cli/bin/
cp include/mpv/*.h mpvx/preview.h dist/sdk/include/mpv/
find build -maxdepth 1 \( -type f -o -type l \) -name "libmpv.so*" -exec cp -a {} dist/sdk/lib/ \;
for dir in dist/cli dist/sdk; do
    mkdir -p "$dir/lib"
    cp /tmp/ff/COPYING.LGPLv2.1 "$dir/FFmpeg-LGPL"
    cp /tmp/pl/LICENSE "$dir/libplacebo-LICENSE"
    cp -a /opt/mpvx/lib/*.so* "$dir/lib/"
    cp /tmp/curl-8.18.0/COPYING "$dir/curl-LICENSE"
    cp -L "$(pkg-config --variable=libdir libnghttp3)/libnghttp3.so.9" "$dir/lib/"
    cp /usr/share/doc/libnghttp3-9/copyright "$dir/nghttp3-LICENSE"
    cp Copyright LICENSE* mpvx/README.md mpvx/RELEASE.md "$dir/"
    cp -r mpvx/results "$dir/"
done
for name in cli sdk; do
    tar -czf "dist/mpvx-$name-linux-$(uname -m).tar.gz" -C dist "$name"
done
bash mpvx/appimage.sh
(cd dist && sha256sum *.tar.gz *.AppImage >SHA256SUMS)
