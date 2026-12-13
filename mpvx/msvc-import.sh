#!/bin/bash
set -euo pipefail
sdk=$1
dll=$sdk/libmpv-2.dll
case "$(llvm-readobj --file-headers "$dll" | awk '/^Arch:/ {print $2}')" in
    x86_64) machine=i386:x86-64 ;;
    aarch64) machine=arm64 ;;
    *) echo "Unsupported DLL architecture" >&2; exit 1 ;;
esac
{
    echo 'LIBRARY libmpv-2.dll'
    echo EXPORTS
    llvm-readobj --coff-exports "$dll" | awk '$1=="Name:" && $2 ~ /^mpv_[a-zA-Z0-9_]+$/ {print $2}'
} >"$sdk/mpv.def"
grep -qx mpv_create "$sdk/mpv.def"
grep -qx mpv_initialize "$sdk/mpv.def"
llvm-dlltool -m "$machine" -d "$sdk/mpv.def" -l "$sdk/mpv.lib"
llvm-nm "$sdk/mpv.lib" | grep -w __imp_mpv_create
