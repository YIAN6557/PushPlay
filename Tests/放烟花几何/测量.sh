#!/bin/zsh -f
# Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
# 逐格量放烟花时身体、尾巴、手脚和道具离车、离地有多远。只算几何，不开窗口。
set -euo pipefail
cd "${0:A:h:h:h}"
work=$(mktemp -d "${TMPDIR:-/tmp}/pp-spark.XXXXXXXX")
trap 'rm -rf -- "$work"; trap - EXIT ZERR' EXIT ZERR
trap 'exit 1' HUP INT TERM
export TMPDIR="$work" CLANG_MODULE_CACHE_PATH="$work/modules"
ulimit -c 0
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx15.0" -module-cache-path "$work/modules" \
    -O -whole-module-optimization {Act*,Pose*,Motion,Model,Contract}.swift Tests/放烟花几何/测量.swift -o "$work/probe"
"$work/probe" "$@"
