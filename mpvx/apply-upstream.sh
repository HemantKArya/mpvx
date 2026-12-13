#!/usr/bin/env bash
# Apply the complete port to another upstream release in a disposable checkout.
set -euo pipefail
target=${1:?Provide an upstream version tag}
[[ "$target" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
if [[ -n "$(git status --porcelain)" ]]; then
    echo 'Use a clean disposable checkout.' >&2
    exit 1
fi
base=$(cat mpvx/upstream-base)
upstream=https://github.com/mpv-player/mpv.git
if ! git cat-file -e "$base^{commit}" 2>/dev/null; then
    git fetch --no-tags --depth=1 "$upstream" "$base"
fi
git fetch --no-tags --depth=1 "$upstream" "refs/tags/$target"
target_commit=$(git rev-parse 'FETCH_HEAD^{commit}')
patch=$(mktemp)
trap 'rm -f "$patch"' EXIT
git diff --binary "$base" HEAD >"$patch"
git read-tree --reset -u "$target_commit"
if git apply --check --index "$patch" 2>/dev/null; then
    git apply --index "$patch"
else
    git apply --index --3way "$patch"
fi
git diff --cached --check "$target_commit"
echo "Applied MPVX to $target ($target_commit)"
