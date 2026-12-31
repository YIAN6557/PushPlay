#!/bin/zsh -f
# Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
# 正式版和离线替身共用资源白名单。
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
function failBuild { print -u2 -- "$1"; exit 1 }

name=PushPlay
output=${0:A:h:h}
scan=0
if [[ ${1:-} == --stub && $# -ge 2 ]]; then
    name=PushPlayT3
    output=${2:A}
    [[ -d $output && ! -e $output/$name.app && ! -L $output/$name.app ]] ||
        failBuild '请为替身指定一个新的临时目录。'
    shift 2
elif [[ ${1:-} == --scan && $# == 1 ]]; then
    scan=1
    shift
fi
debug=0
if [[ ${1:-} == --debug ]]; then debug=1; shift; fi
(( $# == 0 )) || failBuild '用法 scripts/build.sh [--stub 临时目录] [--debug] 或 scripts/build.sh --scan'
cd "${0:A:h:h}"
if [[ $name == PushPlay && $scan == 0 ]]; then
    stage=(Stage*.swift(N))
    (( $#stage )) || failBuild '缺少舞台源文件，请检查源码是否完整。'
fi
if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swiftc >/dev/null 2>&1 ||
   ! sdk=$(xcrun --sdk macosx --show-sdk-version 2>/dev/null) || (( ${sdk%%.*} < 15 )) ||
   ! /usr/bin/python3 -I --version >/dev/null 2>&1; then
    failBuild '请安装或更新 Xcode 命令行工具（macOS 15 SDK 或更新版本），可运行 xcode-select --install。'
fi

# 只清理本次编译目录。替换失败则恢复原包。
# 命令行工具版 Swift 在 TMPDIR 含中文时可能退出。
tmp=${TMPDIR:-/tmp}
[[ $tmp == /* && $tmp != *[^[:ascii:]]* ]] || tmp=/tmp
work=$(mktemp -d "$tmp/pushplay-build.XXXXXXXX")
backup=""
target="$output/$name.app"
function finishBuild {
    if [[ -n $backup && -e $backup && ! -e $target && ! -L $target ]]; then
        mv "$backup" "$target"
    fi
    rm -rf -- "$work"
}
trap finishBuild EXIT
trap 'exit 1' HUP INT TERM
export TMPDIR="$work" CLANG_MODULE_CACHE_PATH="$work/modules"

# 只用命令行工具自带的 Python 标准库。源码检查和打包共用白名单。
/usr/bin/python3 -IB - "$name" "$scan" "$debug" <<'PY'
import json, os, platform, plistlib, re, subprocess, sys
from pathlib import Path

name, scan, debug = sys.argv[1], sys.argv[2] == '1', sys.argv[3] == '1'
stub = name == 'PushPlayT3'
temp = Path(os.environ['TMPDIR'])
app = temp / (name + '.app')
contents = app / 'Contents'
binary = contents / 'MacOS' / name
resources = contents / 'Resources'

def require(ok, message):
    if not ok:
        sys.exit(message)

def read(path):
    require(path.is_file() and not path.is_symlink() and not path.parent.is_symlink()
            and path.stat().st_size, f'文件缺失、空白或为链接：{path.name}')
    return path.read_bytes()

# 只输出问题类别和相对文件名，避免把命中内容带进日志。
def privacy(path, data):
    if path.suffix in ('.bin', '.astc', '.icns'):
        # 压缩块会撞上十位编号，短字符串须有明确分隔符。
        data = b'\n'.join(re.findall(rb'[\x20-\x7e]{12,}|(?<![^\0])[\x20-\x7e]{5,}(?![^\0])', data))
    text = data.decode('utf-8', 'replace')
    require(str(Path.cwd()) not in text and not re.search(r'/(?:Users|Volumes|home|var/folders|tmp)/[^\s/]+|~/(?:bin|Desktop)/', text),
            f'请检查 {path} 中的本机路径')
    require(not re.search(r'[\w.+%-]{1,64}@[\w.-]{1,255}\.[a-zA-Z]{2,24}\b', text),
            f'请检查 {path} 中的邮箱')
    # 可执行文件里有类似编号的 Objective-C 类型编码，用字符串边界识别。
    pattern = r'(?<![^\0\s("])[A-Z0-9]{10}(?![^\0\s)"])' if path.parent.name == 'MacOS' else r'\b[A-Z0-9]{10}\b'
    require(not any(not s.isalpha() and not s.isdigit() for s in re.findall(pattern, text))
            and not re.search(r'(?:DEVELOPMENT_TEAM|TeamIdentifier|Team ID|Apple Development|Developer ID Application).{0,80}\b[A-Z0-9]{10}\b', text),
            f'请检查 {path} 中的团队编号')

# 复用载入时的结构检查。逐顶点验证只编进临时程序。
def checkModels(actors):
    checker = temp / 'ModelCheck'
    run('xcrun', 'swiftc', '-swift-version', '5', '-parse-as-library', '-D', 'CHECK_MODELS',
        '-module-cache-path', os.environ['CLANG_MODULE_CACHE_PATH'], 'Model.swift', 'ActMath.swift', '-o', checker)
    require(subprocess.run([checker, *actors]).returncode == 0, '模型检查未通过')

def run(*args):
    subprocess.run(args, check=True)

def build():
    info = plistlib.loads(read(Path('Info.plist')))
    require(info['CFBundleIdentifier'] == 'local.pushplay.app' and info['CFBundleShortVersionString'] == '1.0.1'
            and info['CFBundleExecutable'] == 'PushPlay' and info['LSMinimumSystemVersion'] == '15.0',
            '请核对 Info.plist 的标识、版本和最低系统')
    actors = info['PushPlayCharacters']
    require(actors and len(actors) == len(set(actors)) and
            all(re.fullmatch('[a-z][a-z0-9_]*', key) and key not in
                {'car','tape','extra','decals'} for key in actors), '请检查角色名单')
    files = [Path(key + '.metal') for key in ('Geometry','Light','Raccoon','Car','Surface','FireworkProps','Firework')]
    files += [Path('Data', key + '.' + ext) for key in ('car','tape',*actors,'extra','decals')
              for ext in (('json','bin') if key in ('extra','decals') else ('json','bin','astc'))]
    files += [Path('music', key) for key in ('album.applescript','art.applescript','library.js','play.js','status.js')]
    for notice in ('LICENSE.md', 'THIRD_PARTY.md'):
        if Path(notice).is_file():
            files.append(Path(notice))
    icon = Path('Resources/PushPlay.icns')
    if icon.exists():
        files.append(icon)
        info['CFBundleIconFile'] = icon.name

    sources = sorted(p for p in Path().glob('*.swift')
                     if not p.name.startswith('Stub_') and p.name not in ('Bench.swift', 'Export.swift'))
    if stub:
        sources = [p for p in sources if p.stem.startswith(('App','Music','Act','Pose'))
                   or p.stem in ('main','Menu','Strings','Audio','Spectrum','Contract','Motion','Model')]
        sources.append(Path("Tests/Stub_Stage.swift"))
        info.update(CFBundleIdentifier='local.pushplay.t3', CFBundleName=name, CFBundleExecutable=name)
    if scan:
        sources.extend(Path('Tests').glob('Stub_*.swift'))
    for path in [*sources, Path('Info.plist'), Path('scripts/build.sh'), Path('scripts/check.sh')]:
        privacy(path, read(path))
    if scan:
        for path in files:
            privacy(path, read(path))
        checkModels(actors)
        print(f'发布源码与 {len(files)} 个资源检查通过')
        return

    binary.parent.mkdir(parents=True)
    resources.mkdir()
    cache = ['-module-cache-path', os.environ['CLANG_MODULE_CACHE_PATH']]
    run('xcrun','swift', *cache, '-D','LOCALIZE','Strings.swift', resources)
    keys = {'NSAppleEventsUsageDescription', 'NSAudioCaptureUsageDescription'}
    locales = {}
    for tag in ('en','zh-Hans','zh-Hant'):
        path = Path(tag + '.lproj/InfoPlist.strings')
        row = plistlib.loads(read(resources / path))
        require(row.keys() == keys and all(s.strip() for s in row.values()), f'权限说明不全：{tag}')
        locales[tag] = row
    require(all(locales['en'][k] != locales[tag][k] for k in keys for tag in ('zh-Hans','zh-Hant')),
            '缺少中文权限说明')
    info.update(locales['en'])
    (contents / 'Info.plist').write_bytes(plistlib.dumps(info))
    expected = {Path(tag + '.lproj/InfoPlist.strings') for tag in locales}
    for path in files:
        dest = Path(path.name) if path == icon else path
        (resources / dest).parent.mkdir(exist_ok=True)
        (resources / dest).write_bytes(read(path))
        expected.add(dest)
    checkModels(actors)
    args = ['-O','-whole-module-optimization'] + (['-D','DEBUG'] if debug else [])
    if stub:
        args.extend(['-D','T3_STUB'])
    run('xcrun','swiftc','-swift-version','5','-target',platform.machine()+'-apple-macosx15.0',
        *cache, '-file-prefix-map', str(Path.cwd())+'=.', *args, *sources, '-o', binary)
    run('plutil','-lint','-s', contents/'Info.plist', *resources.glob('*.lproj/InfoPlist.strings'))
    require(debug or b'--do' not in read(binary), '发布版不能含调试入口')
    require({p.relative_to(resources) for p in resources.rglob('*') if p.is_file()} == expected, '包内资源与白名单不符')
    for path in files:
        dest = Path(path.name) if path == icon else path
        require(read(path) == read(resources/dest), f'资源复制不完整：{path}')

    def scanBundle():
        for path in contents.rglob('*'):
            require(not path.is_symlink(), '包内不能有链接')
            if path.is_file():
                privacy(path.relative_to(contents), read(path))
    run('codesign','--force','--timestamp=none','--sign','-',app)
    run('codesign','--verify','--strict',app)
    scanBundle()
    print(f'签名、权限、隐私和 {len(expected)} 个资源检查通过')

try:
    build()
except subprocess.CalledProcessError as error:
    sys.exit(f'{error.cmd[0]} 执行失败')
except (OSError, ValueError, TypeError, KeyError, plistlib.InvalidFileException):
    sys.exit('构建失败，请核对文件权限、Info.plist 和模型数据。')
PY

if (( scan )); then exit 0; fi
if [[ $name == PushPlay && ( -e $target || -L $target ) ]]; then
    mkdir -p _旧版本
    backup="_旧版本/PushPlay-$(date +%Y%m%d-%H%M%S)-$$.app.bak"
    mv "$target" "$backup"
fi
mv "$work/$name.app" "$target"
print "已生成 $name.app"
