#!/bin/bash
set -eu
# Build pinned playback dependencies in an isolated CI container.
pins=$PWD/mpvx/mobile.sha256
cd /tmp
curl -fsSL --retry 4 --retry-all-errors https://curl.se/download/curl-8.18.0.tar.xz -o curl.tar
grep '  curl.tar$' "$pins" | sha256sum -c -
tar xf curl.tar
(cd curl-8.18.0 && ./configure --prefix=/opt/mpvx --with-openssl --with-openssl-quic \
    --with-nghttp3 --disable-static --without-libpsl --disable-ldap --disable-ldaps &&
    make -j"$(nproc)" install)
LD_LIBRARY_PATH=/opt/mpvx/lib /opt/mpvx/bin/curl -V | grep -w HTTP3
if [ ! -d pl ]; then
    git clone --filter=blob:none https://github.com/haasn/libplacebo.git pl
    git -C pl checkout ac109d5af25577ad7deaab275ca7db73962e3112
    git -C pl submodule update --init --recursive --depth 1
fi
if [ ! -d ff ]; then
    git init ff
    git -C ff fetch --depth=1 https://github.com/FFmpeg/FFmpeg.git 22b33bc19642b4bb46470fb06dd78706c07d8eb9
    git -C ff checkout FETCH_HEAD
fi
meson setup pl/out pl --prefix=/opt/mpvx --libdir=lib -Ddemos=false -Dbuildtype=release
ninja -C pl/out -j8 install
cd ff
./configure --prefix=/opt/mpvx --enable-shared --disable-static --disable-doc \
    --disable-programs --disable-debug --enable-libxml2 --enable-openssl
make -j"$(nproc)" install
