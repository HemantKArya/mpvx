#!/bin/bash
set -euo pipefail
export PKG_CONFIG_PATH=/opt/mpvx/lib/pkgconfig:${PKG_CONFIG_PATH:-}
export LD_LIBRARY_PATH=/opt/mpvx/lib:${LD_LIBRARY_PATH:-}
rustc --edition=2021 --test mpvx/policy.rs -o build/test-policy
build/test-policy
cargo test --locked --manifest-path mpvx/rust/Cargo.toml --target-dir build/mpvx-cargo
meson test -C build --print-errorlogs
cc -O2 -I. -Ibuild -Iinclude mpvx/test-spool.c $(pkg-config --cflags --libs libavutil) -o build/test-spool
build/test-spool
# Fixture generation must use the distro ffmpeg's own set of libraries.
python3 mpvx/test.py
python3 mpvx/test-hls.py
python3 mpvx/test-hls.py --dash
