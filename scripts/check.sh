#!/bin/zsh -f
# Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
# 只跑独立替身。所有组都用假资料，不启动音乐或申请权限。
set -euo pipefail
unsetopt BG_NICE
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "${0:A:h:h}"
if ! xcrun --find swiftc >/dev/null 2>&1 || ! /usr/bin/python3 -I --version >/dev/null 2>&1; then
    print -u2 '请先安装 Xcode 命令行工具，可运行 xcode-select --install。'
    exit 1
fi
mode=${1:-all}
case $mode in
    all|quick|packages|stage) ;;
    *) print -u2 '用法 scripts/check.sh [quick|packages|stage]'; exit 2 ;;
esac
tmp=${TMPDIR:-/tmp}
[[ $tmp == /* && $tmp != *[^[:ascii:]]* ]] || tmp=/tmp
work=$(mktemp -d "$tmp/pushplay-check.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
trap 'exit 1' HUP INT TERM
export TMPDIR="$work" CLANG_MODULE_CACHE_PATH="$work/modules"
ulimit -c 0

# 各子进程独立记录输出，失败也等其余组清理完。
function checkGroup {
    local group=$1
    shift
    local SECONDS=0
    "$@"
    if (( SECONDS >= 60 )); then
        print -u2 -- "$group 组超过一分钟"
        case $group in compile|stage|release|debug) ;; *) return 1 ;; esac
    fi
    print -- "通过 $group 组，${SECONDS} 秒"
}
function compileTests {
    xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx15.0" \
        -module-cache-path "$work/modules" -O -whole-module-optimization -D T3_CHECK -D T3_STUB -D DEBUG \
        main.swift App*.swift Music*.swift Menu.swift Strings.swift Audio.swift Spectrum.swift \
        Contract.swift Model.swift Motion.swift Act*.swift(N) Pose*.swift(N) \
        Tests/Stub_Stage.swift Tests/Stub_AppChecks.swift Tests/Stub_MusicChecks.swift Tests/Stub_AlbumChecks.swift Tests/Stub_AudioChecks.swift -o "$work/PushPlayT3"
}
# 真实动作和舞台联测，不创建窗口。
function checkStage {
    local -a sources opts
    sources=(App*.swift Music*.swift Menu.swift Strings.swift Audio.swift Spectrum.swift Contract.swift
             {Act*,Pose*,Motion}.swift {Stage*,Car,Scene,Window,Renderer,Model,Festival,Label,Firework*}.swift)
    opts=(-swift-version 5 -target "$(uname -m)-apple-macosx15.0" -module-cache-path "$work/stage-cache")
    mkdir "$work/stage"
    xcrun swiftc "${opts[@]}" -typecheck -whole-module-optimization main.swift "${sources[@]}"
    xcrun swiftc "${opts[@]}" -j 5 -D T3_STUB Tests/Stub_Stage.swift Tests/Stub_StageChecks.swift Tests/Stub_ShakeChecks.swift Tests/Stub_Dizzy*Checks.swift Tests/Stub_FireworkChecks.swift \
        "${sources[@]}" -o "$work/stage/PushPlayT3"
    "$work/stage/PushPlayT3"
}
function checkPackage {
    local dir="$work/$1" expected=0
    local -a flags=()
    mkdir "$dir"
    if [[ $1 == debug ]]; then flags=(--debug); expected=1; fi
    scripts/build.sh --stub "$dir" "${flags[@]}"
    local app="$dir/PushPlayT3.app/Contents" result
    [[ $(plutil -extract CFBundleIdentifier raw "$app/Info.plist") == local.pushplay.t3 ]] || return 1
    local linked=$(otool -L "$app/MacOS/PushPlayT3")
    [[ -n $linked && $linked != *WebKit* ]] || return 1
    result=$("$app/MacOS/PushPlayT3" --do 0:festival)
    print -r -- "$result"
    [[ $result == *"新春开关 $expected" ]] || return 1
}
typeset -a names pids
function launchGroup {
    local group=$1
    names+=("$group")
    checkGroup "$@" >"$work/$group.log" 2>&1 &
    pids+=($!)
}
function finishGroups {
    local i name failed=0
    for (( i=1; i <= $#names; i++ )); do
        name=${names[i]}
        if ! wait "${pids[i]}"; then
            print -u2 -- "未通过 $name 组"
            cat "$work/$name.log" >&2
            failed=1
        else
            grep -Ev '^( *[0-9]+ +\|| +\||$)' "$work/$name.log" | grep -vE '(DVTFilePathFSEvents|DVTDeveloperPaths|types.h:91:9:)' || true
        fi
    done
    names=(); pids=()
    return $failed
}
if [[ $mode == stage ]]; then
    launchGroup stage checkStage
    launchGroup geometry /bin/zsh Tests/晃晕几何/测量.sh
    launchGroup sparks /bin/zsh Tests/放烟花几何/测量.sh
    finishGroups
    exit 0
fi
if [[ $mode != packages ]]; then
    launchGroup stage checkStage
    launchGroup geometry /bin/zsh Tests/晃晕几何/测量.sh
    launchGroup sparks /bin/zsh Tests/放烟花几何/测量.sh
    launchGroup compile compileTests
    launchGroup scan scripts/build.sh --scan
fi
if [[ $mode != quick ]]; then
    launchGroup release checkPackage release
    launchGroup debug checkPackage debug
fi
finishGroups
if [[ $mode != packages ]]; then
    for group in system library ranking updates playback handoff stress music album audio zh zh-Hant en; do
        mkdir "$work/$group"
        launchGroup "$group" "$work/PushPlayT3" "$group" "$work/$group" -AppleLanguages "($group)"
    done
    finishGroups
fi
