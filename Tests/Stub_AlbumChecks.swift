// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation

@MainActor
private func pureAlbum(_ source: String) -> String {
    precondition(!source.contains("application") && !source.contains("tell ") && !source.contains("Music"))
    let script = NSAppleScript(source: source)!
    var error: NSDictionary?
    var result = script.executeAndReturnError(&error)
    if error?["NSAppleScriptErrorNumber"] as? Int == -600 {
        error = nil
        result = script.executeAndReturnError(&error)
    }
    precondition(error == nil, "专辑离线脚本错误 \(String(describing: error))")
    return result.stringValue ?? ""
}

@MainActor
func checkAlbums(_ root: URL) throws {
    let fm = FileManager.default
    let dir = root.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let scripts = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("music")
    let source = try String(contentsOf: scripts.appendingPathComponent("album.applescript"), encoding: .utf8)
    var failed = 0
    func check(_ ok: Bool, _ line: String) {
        if !ok { failed += 1 }
        print(ok ? "通过" : "失败", line)
    }
    let pure = String(source[source.range(of: "on marked(")!.lowerBound...])
    let choice = pureAlbum("""
    set marks to {"标记", "mark"}
    set hits to {}
    repeat with p in {{"PushPlay","标记","AA"}, {"PushPlay","mark","BB"}, {"PushPlay","","CC"}, {"Pushplay","mark","DD"}, {"PushPlay","Márk","EE"}, {"别的","标记","FF"}}
        if my marked(item 1 of p, item 2 of p, marks) then set end of hits to item 3 of p
    end repeat
    set tokenList to my joined({my joined({"1","2"}, ","), my joined({}, ",")}, ":")
    set row to my joined({"F0", my joined(hits, ","), tokenList, my joined({"1","2","3"}, ",")}, "|")
    if my splitText(row, "|") is not {"F0","AA,BB","1,2:","1,2,3"} then return "编号顺序或空歌单不符"
    return my joined(hits, ",")
    \(pure)
    """)
    check(choice == "AA,BB", "M1 仅命中中英文两种标记，排除同名、改名、近似标记")
    let columns = pureAlbum("""
    set ids to {"A","B"}
    if my inOrder(ids, {1,1}, {2,1}, ids, {"B","A"}, "A") is not {} then return "调序"
    if my inOrder(ids, {1,1}, {2,1}, {"B","A"}, ids, "A") is not {} then return "调序又恢复"
    if my inOrder(ids, {1}, {1,2}, ids, ids, "A") is not {} then return "缺列"
    if my inOrder(ids, {1,1}, {1,2}, ids, ids, "C") is not {} then return "无代表曲"
    if my inOrder(ids, {missing value,0}, {2,1}, ids, ids, "A") is not {"B","A"} then return "缺碟号"
    set ids to {"D","C","B","A","E"}
    return my joined(my inOrder(ids, {2,1,1,1,2}, {1,3,2,1,1}, ids, ids, "A"), ",")
    \(pure)
    """)
    check(columns == "A,B,C,D,E", "M3 拒绝等长调序、缺列和缺代表曲，按碟号曲号稳定排序")
    precondition(source.components(separatedBy: "set afterIDs to persistent ID").count == 3)
    precondition(source.components(separatedBy: "and artist is who").count == 6)
    precondition(!source.contains("play pl") && !source.contains("play t with once"))
    precondition(source.contains("special kind of info is not none") && source.contains("smart of info"))
    func file(_ key: String) -> URL { dir.appendingPathComponent(key) }
    func put(_ name: String, _ value: String) throws {
        try Data(value.utf8).write(to: file(name), options: .atomic)
    }
    func get(_ name: String) -> String { (try? String(contentsOf: file(name), encoding: .utf8)) ?? "" }
    let tool = file("tool")
    try #"""
    #!/bin/sh
    set -eu
    cd "${0%/*}"
    if [ "$1" = -l ]; then
        test "${3##*/}" = play.js
        printf '>'
        test "$(cat)" = 1
        printf '%s' "$4" >> played
        printf '{"playlist":"%s","tracks":["A"]}' "$4"
        exit 0
    fi
    test "${1##*/}" = album.applescript
    case "$5" in
        prepare) cat snapshot ;;
        create) printf + >> changed; echo AA ;;
        write)
            IFS='|' read -r scope id old new < "$6" || :
            printf '%s' "$id" >> changed
            case "$(cat mode)" in
                empty) printf '' > tracks; echo failed; exit ;;
                half) printf 1 > tracks; echo failed; exit ;;
                slow) printf 1 > tracks; /bin/sleep 0.35 ;;
                orphan)
                    exec 3<&0
                    (
                        n=0
                        while [ ! -e release ] && [ "$n" -lt 100 ]; do n=$((n+1)); /bin/sleep 0.02; done
                        exec 3<&-
                        printf 1 > released
                    ) </dev/null >/dev/null 2>&1 &
                    echo timeout; exit ;;
                late) printf '%s' "$new" > tracks; echo timeout; exit ;;
            esac
            printf '%s' "$new" > tracks
            echo "$id" ;;
        *) exit 1 ;;
    esac
    """#.write(to: tool, atomically: true, encoding: .utf8)
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
    func prepare(_ plan: String, mode: String = "") throws -> MusicScripts.Result {
        try put("snapshot", plan)
        try put("changed", "")
        try put("mode", mode)
        return MusicAlbum.prepare(id: "al-1", marks: playlistMarks, scripts: scripts,
                                  runner: MusicScripts(tool: tool), token: 0, directory: dir)
    }
    func expect(_ plan: String, _ result: String, _ writes: String) throws {
        let r = try prepare(plan)
        precondition(r.out == result && r.ok == !writes.isEmpty && get("changed") == writes,
                     "返回 \(r)，预期 \(result)，写入 \(get("changed"))")
    }
    try expect("F0|\(choice)|E:D|1,2,3", "ambiguous", "")
    try expect("F0|AA,BB|:|1,2,3", "ambiguous", "")
    try expect("F0|BB|D|1,2,3", "BB", "BB")
    try expect("F0|AA,BB|E:D|1,2,3", "BB", "BB")
    try expect("F0|CC,DD|E:D|1,2,3", "ambiguous", "")
    try expect("F0|DD|E|1,2,3", "DD", "DD")
    try expect("F1|AA,DD|E:D|1,2,3", "ambiguous", "")
    try expect("F1|||1,2,3", "AA", "+AA")
    try expect("F0|AA,DD|E:D|1,2,3", "DD", "DD")
    try expect("F0|DD,DD|E:E|1,2,3", "DD", "DD")
    try expect("F0|DD|E|2,3", "failed", "")
    try expect("F0|DD|E|1,,2", "failed", "")
    check(get("album-F0.txt") == "F0|DD", "M1 双语冲突零写入，登记、迁移、换库、唯一候选、零命中与去重")
    for mode in ["empty", "half", "late"] {
        let r = try prepare("F2|BB|A,A|1,2,3", mode: mode)
        let attr = try fm.attributesOfItem(atPath: file("album-F2.txt").path)
        precondition(!r.ok && attr[.posixPermissions] as? Int == 0o600)
        precondition(get("album-F2.txt") == "F2|BB|A,A|1,2,3")
        let partial = get("tracks")
        try expect("F2|BB|A|1,2,3", "edited", "")
        try expect("F2|BB|1,3|1,2,3", "edited", "")
        try expect("F2|BB|\(partial)|1,2,3", "BB", "BB")
        precondition(get("tracks") == "1,2,3" && get("album-F2.txt") == "F2|BB")
    }
    check(get("album-F2.txt") == "F2|BB", "M2 首曲前、半盘、末曲超时，重试原盘并保留外部修改")

    // 写入进程保有锁。上级进程退出，下一次选专辑仍须等锁释放。
    let late = try prepare("F4|AA|A|1,2,3", mode: "orphan")
    precondition(!late.ok && late.out == "timeout")
    let blocked = try prepare("F4|AA|1|1,2,3")
    try put("release", "")
    check(!blocked.ok && blocked.out == "timeout" && get("changed").isEmpty, "M2 写入子进程继承锁")
    let until = Date().addingTimeInterval(3)
    while get("released").isEmpty {
        precondition(Date() < until)
        Thread.sleep(forTimeInterval: 0.01)
    }
    try expect("F4|AA|1|1,2,3", "AA", "AA")
    // 调用方超时也不能杀掉正在逐曲复制的进程。
    let slow = MusicScripts(tool: tool)
    try put("mode", "slow")
    try put("tracks", "")
    try put("plan", "F5|AA||1,2,3")
    let timeout = slow.run(["album.applescript", "al-1", "标记", "mark", "write", file("plan").path],
                           timeout: 0.1, kind: .write, revision: 0)
    slow.close(final: true)
    let deadline = Date().addingTimeInterval(2)
    while get("tracks") != "1,2,3" && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
    check(!timeout.ok && timeout.out == "timeout" && get("tracks") == "1,2,3", "M2 等待超时后写入仍能完成")
    for quit in [false, true] {
        try put("snapshot", "F3|AA|A,B,C|1,2,3")
        try put("mode", "slow")
        try put("tracks", "ABC")
        try put("played", "")
        let service = Music(resources: dir, app: MusicApp(url: { tool }, running: { true }, open: { _,_ in fatalError() }),
                            runner: MusicScripts(tool: tool), cache: dir.appendingPathComponent("cache"))
        var replied = false, closed = false, swapped = false
        service.play("al-1") { reason, ok in
            precondition(!ok && reason == "cancelled")
            replied = true
        }
        func wait(_ ready: () -> Bool) {
            let until = Date().addingTimeInterval(4)
            while !ready() {
                precondition(Date() < until)
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            }
        }
        wait { get("tracks") == "1" }
        let start = Date()
        if quit { service.hush { closed = true } }
        else { service.play("pl-BB") { _, ok in swapped = ok } }
        let conflict = MusicAlbum.prepare(id: "al-1", marks: playlistMarks, scripts: scripts,
                                          runner: MusicScripts(tool: tool), token: 0, directory: dir)
        precondition(!conflict.ok && conflict.out == "timeout")
        wait { replied && (quit || swapped) }
        if !quit { service.disown(); service.hush { closed = true } }
        wait { closed }
        let elapsed = Int(-start.timeIntervalSinceNow * 1000)
        let count = get("tracks").split(separator: ",").count
        check(get("tracks") == "1,2,3" && get("played") == (quit ? "" : "BB") && elapsed < 3000,
              "M2 写入首曲后\(quit ? "退出" : "换盘")，最终 \(count)/3，等 \(elapsed) 毫秒")
    }
    precondition(failed == 0)
}

#if ALBUM_CHECK
@main
struct AlbumCheck {
    @MainActor static func main() throws { try checkAlbums(FileManager.default.temporaryDirectory) }
}
#endif
