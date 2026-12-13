#!/bin/bash
set -euo pipefail
arch=$(uname -m)
case "$arch" in
    x86_64) digest=2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d ;;
    aarch64) digest=00cbdfcf917cc6c0ff6d3347d59e0ca1f7f45a6df1a428a0d6d8a78664d87444 ;;
    *) exit 1 ;;
esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl -fsSL --retry 4 --retry-all-errors \
    "https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-$arch" -o "$work/runtime"
echo "$digest  $work/runtime" | sha256sum -c -
app=$work/AppDir
mkdir "$app"
cp -a dist/cli "$app/usr"
cp etc/mpv.{svg,desktop} "$app/"
cat >"$app/AppRun" <<'RUN'
#!/bin/sh
base=$(dirname "$(readlink -f "$0")")/usr
export LD_LIBRARY_PATH="$base/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$base/bin/mpv" "$@"
RUN
chmod +x "$app/AppRun"
mksquashfs "$app" "$work/fs" -noappend -root-owned -comp zstd -no-progress
out=dist/mpvx-linux-$arch.AppImage
cat "$work/runtime" "$work/fs" >"$out"
chmod +x "$out"
"$out" --appimage-extract-and-run --version
