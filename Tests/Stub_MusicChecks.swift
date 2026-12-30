// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import JavaScriptCore
import CoreGraphics
import ImageIO

// 只在 JavaScriptCore 里给脚本传入假对象。进程层只调自己的假工具和 /bin/sh。
@MainActor func checkMusic(_ directory: URL) throws {
    let dir = directory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let tests = MusicChecks(dir: dir)
    try tests.prepare()
    tests.checkScripts()
    tests.checkRunner()
    try tests.checkApp()
    try tests.checkOwnership()
    try tests.checkArtwork()
    print("音乐离线检查通过，涵盖大库、空库、播放归属、载入、用户换歌、删歌、拒绝、超时和封面缓存")
}

@MainActor func checkRanking(_ directory: URL) throws { try MusicChecks(dir: directory).ranking() }

@MainActor private struct MusicChecks {
    let dir: URL
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    var tool: URL { dir.appendingPathComponent("fake") }
    var scripts: URL { root.appendingPathComponent("music") }

    func prepare() throws {
        let script = #"""
        #!/bin/sh
        set -eu
        cd "${0%/*}"
        case "$1" in
          -l)
            case "$3" in
              */library.js)
                test -n "$4" && test -n "$5" && test "$#" = 6
                if [ "$6" = probe ]; then
                  if [ -f slowProbe ]; then echo 1 > probing; exec /bin/sleep 5; fi
                  echo '36/2/3'
                else
                  test "$6" = read
                  cat > picked
                  printf '{"items":[]}'
                fi ;;
              */play.js)
                if [ "$4" = DD ]; then echo 1 > beforePlay; /bin/sleep 0.3; fi
                printf '>'
                test "$(cat)" = 1
                echo "$4" >> played
                case "$4" in
                  DE) echo "removed (-1728)" >&2; exit 1 ;;
                  FE) echo '{"playlist":"00","tracks":["B"]}'; exit 0 ;;
                  EE) echo 1 > inflight; /bin/sleep 0.9 ;;
                  EF) echo 1 > overdue; exec /bin/sleep 4 ;;
                esac
                printf '{"playlist":"%s","tracks":["A","B"]}' "$4" ;;
              */status.js)
                echo "$#" >> checks
                if [ -f denied ]; then echo "private (-1743)" >&2; exit 1; fi
                if [ -f stalled ]; then echo 1 > querying; exec /bin/sleep 5; fi
                if [ "$#" -eq 5 ]; then echo "$4/$5" >> stopped; fi
                cat current ;;
              *) exit 1 ;;
            esac ;;
          */album.applescript)
            test -n "$3" && test -n "$4"
            if [ "$2" = al-FF ]; then echo 1 > preparing; exec /bin/sleep 5; fi
            if [ "$5" = prepare ]; then echo "F0|AA|E|A,${2#al-},B"; else echo AA; fi ;;
          */art.applescript)
            echo "$2" >> requests
            if [ -f missingArt ]; then echo none; exit 0; fi
            if [ -f failedArt ]; then echo failed; exit 0; fi
            case "$2" in
              pl-ABC) echo "$3" > pending; exec /bin/sleep 5 ;;
              pl-BAD) echo none ;;
              *) cp sample.png "$3"; echo ok ;;
            esac ;;
          -e) echo "$2" >> controls ;;
          *) exit 1 ;;
        esac
        """#
        try script.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        let sample = dir.appendingPathComponent("sample.png")
        let dest = CGImageDestinationCreateWithURL(sample as CFURL, "public.png" as CFString, 1, nil)!
        let bitmap = CGContext(data: nil, width: 800, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        CGImageDestinationAddImage(dest, bitmap.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(dest))
    }

    private func waitFor(_ ready: () -> Bool) {
        let until = Date().addingTimeInterval(4)
        while !ready() {
            precondition(Date() < until, "等待模拟回调超时")
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func code(_ file: String) -> String {
        try! String(contentsOf: scripts.appendingPathComponent(file), encoding: .utf8)
    }

    @discardableResult private func js(_ file: String, _ test: String) -> String {
        let context = JSContext()!
        let source = """
            const marks = \(String(decoding: try! JSONEncoder().encode(playlistMarks), as: UTF8.self));
            const check = value => { if (!value) throw Error("断言失败"); };
            const M = { running: () => true };
            const Application = () => M;
            \(code(file))
            \(test)
            """
        let value = context.evaluateScript(source)
        if let error = context.exception { fatalError("\(file) 第 \(error.forProperty("line")!) 行 \(error)") }
        return value?.toString() ?? ""
    }

    func ranking() throws {
        let test = #"""
        (() => {
          const clock = Date.now;
          let now = Date.UTC(2026, 3, 1, 12), columns = 0, serial = 0;
          Date.now = () => now;
          const ago = days => new Date(now - days * 86400000);
          const many = (n, make) => Array.from({ length: n }, (_, i) => make(i));
          const song = (album, plays = 0, days = 0, extra = {}) => ({
            persistentID: (++serial).toString(16), album, albumArtist: '', artist: '听众',
            mediaKind: 'song', playedCount: plays, playedDate: plays ? ago(days) : null,
            dateAdded: ago(180), favorited: false, ...extra,
          });
          const list = (name, rows, extra = {}) => ({
            persistentID: (++serial).toString(16), name, rows, class: 'userPlaylist', specialKind: 'none',
            description: '', favorited: false, ...extra,
          });
          function tracks(rows) {
            const data = { get length() { return rows.length; } };
            for (const key of ['persistentID', 'album', 'artist', 'albumArtist', 'mediaKind',
              'playedCount', 'playedDate', 'dateAdded', 'favorited']) {
              data[key] = () => { columns++; return rows.map(row => row[key]); };
            }
            return data;
          }
          function library(rows, lists = []) {
            const P = lists.map(entry => ({ tracks: tracks(entry.rows), description: () => entry.description,
              persistentID: () => entry.persistentID }));
            P.whose = ({ persistentID }) => P.filter(p => p.persistentID() === persistentID);
            P.duration = () => lists.map(entry => entry.rows.length * 180);
            for (const key of ['name', 'persistentID', 'specialKind', 'class', 'favorited']) {
              P[key] = () => lists.map(entry => entry[key]);
            }
            M.playlists = P;
            M.libraryPlaylists = rows ? [{ tracks: tracks(rows) }] : [];
            M.running = () => true;
            columns = 0;
            return rows && M.libraryPlaylists[0].tracks;
          }
          const read = (picks = {}, action = 'read') => run([...marks, action, JSON.stringify(picks)]);
          const probe = () => run([...marks, 'probe']);
          const shelf = picks => JSON.parse(read(picks));
          const names = picks => shelf(picks).items.map(t => t.name);
          const same = (a, b) => check(JSON.stringify(a) === JSON.stringify(b));

          // M3。读完名称才调序，以及读名称前调序、下一列又恢复，两种都不能拼错盘。
          function checkReordering() {
            for (const restore of [false, true]) {
              const pair = [song('甲'), song('乙')];
              const pairLists = [list('甲', pair.slice(0, 1)), list('乙', pair)];
              library(pair, pairLists);
              const P = M.playlists, name = P.name, duration = P.duration;
              P.name = () => {
                if (restore) pairLists.reverse();
                const result = name();
                if (!restore) pairLists.reverse();
                return result;
              };
              if (restore) P.duration = () => { pairLists.reverse(); return duration(); };
              check(read() === 'failed');

              const T = library(pair), album = T.album, artist = T.albumArtist;
              T.album = () => {
                if (restore) pair.reverse();
                const result = album();
                if (!restore) pair.reverse();
                return result;
              };
              if (restore) T.albumArtist = () => { pair.reverse(); return artist(); };
              check(read() === 'failed');
            }
            // 真正查曲目时索引已换，仍须按编号找歌单，不能串用曲数。
            const rows = [song(''), song('')];
            const lists = [list('甲', rows.slice(0, 1)), list('乙', rows)];
            library(rows, lists);
            M.playlists.reverse();
            same(shelf().items.map(t => [t.name, t.id, t.count]),
              lists.map(l => [l.name, 'pl-' + l.persistentID, l.rows.length]));
            M.playlists.whose = () => [M.playlists[0]];
            check(read() === 'failed');

            // 单次调序后稳定，第二轮应从头重新取列，不保留第一轮的编号。
            const pair = [song('甲'), song('乙')];
            const T = library(pair), album = T.album;
            let calls = 0;
            T.album = () => {
              const names = album();
              if (++calls === 1) pair.reverse();
              return names;
            };
            const result = read();
            check(result !== 'failed' && calls === 2);
            same(JSON.parse(result).items.map(t => [t.id, t.name]),
              pair.map(song => ['al-' + song.persistentID, song.album]));
          }
          checkReordering();

          // 36 首，无记录时仍按歌单原序、专辑加入时间。封面、选盘只用原编号。
          const rows = many(36, i => song('专辑' + Math.floor(i / 6), 0, 0, { dateAdded: ago(40 - i) }));
          const lists = many(5, i => list('歌单' + i, rows.slice(6 * i, 6 * i + 6)));
          lists[3].favorited = true;
          lists[4].class = 'subscriptionPlaylist';
          library(rows, lists);
          same(names(), ['歌单0', '歌单1', '歌单2', '专辑5', '专辑4', '专辑3', '歌单3', '歌单4', '专辑2', '专辑1', '专辑0']);
          check(shelf().tracks === 36 && shelf().signature === probe());
          check(read() === run(marks) && !/reason|playedCount|playedDate|favorited|songs|score|added/.test(read()));
          rows[0].playedCount = 5;
          rows[0].playedDate = ago(1);
          same(names().slice(0, 4), ['歌单0', '歌单3', '歌单4', '专辑0']);
          check(read() === read() && JSON.parse(read({}, 'report')).items.every(t => !!t.reason));
          library(rows, lists.slice(0, 1));
          check(shelf().items.slice(0, 6).filter(t => t.kind === 'album').length === 5);
          library(rows.slice(0, 1), lists);
          check(shelf().items.slice(0, 6).filter(t => t.kind === 'playlist').length === 5);

          // 全是单曲。过期和未来的选盘、播放与加入时间都不能占住首位。
          const singles = [
            song('缺日期', 5, 0, { playedDate: null }), song('未来', 5, 0, { playedDate: ago(-1) }),
            song('旧歌', 99, 600), song('新歌', 0, 0, { dateAdded: ago(1) }), song('近听', 4, 2),
            song('喜爱', 4, 2, { favorited: true }), song('零次', 0, 0, { dateAdded: ago(-1) }),
          ];
          library(singles);
          same(names(), ['喜爱', '近听', '旧歌', '缺日期', '未来', '新歌', '零次']);
          const id = 'al-' + singles[1].persistentID;
          same(names({ [id]: [+ago(-1), +ago(91), '今天'] }), names());
          const once = names({ [id]: [now] });
          check(once.indexOf('未来') < once.indexOf('缺日期'));
          same(names({ [id]: many(128, () => now) }), once);
          const heat = times => tapeScore({ songs: [], kind: 'album' }, times, now);
          check(heat([now]) === 0.02 && heat(many(128, () => now)) === 0.04);
          library([song('昨天听一次', 1, 1), song('三月前听八次', 8, 90)]);
          same(names(), ['三月前听八次', '昨天听一次']);
          const one = song('一首', 4, 2);
          for (const plays of [1, 4, 15, 2000]) {
            const equal = [song('一首', plays, 2), ...many(50, () => song('五十首', plays, 2))];
            library(equal);
            same(names(), ['一首', '五十首']);
            equal.reverse();
            same(names(), ['五十首', '一首']);
          }
          library([song('封顶', 15, 1), ...many(50, () => song('高次数', 5000, 1))]);
          same(names(), ['封顶', '高次数']);
          library([song('没听过', 0, 0, { dateAdded: ago(3) }),
            song('未知时间', 0, 0, { playedDate: new Date(NaN), dateAdded: ago(-1), favorited: true })]);
          same(names(), ['没听过', '未知时间']);
          library([song('同名', 1, 2, { artist: '甲' }), song('同名', 1, 2, { artist: '乙' }),
            song('同名', 1, 2, { albumArtist: '合辑', artist: '丙' }), song('同名', 1, 2, { albumArtist: '合辑' })]);
          same(shelf().items.map(t => t.artist), ['甲', '乙', '合辑']);

          // 只有歌单，部分歌曲只出现在订阅里。缺喜爱标记时三种系统默认名也能加分。
          for (const labels of [['自建', '喜爱歌曲', '本周'], ['自建', '喜愛的歌曲', '這週'], ['Mine', 'Favorite Songs', 'Weekly']]) {
            library(null, [
              list(labels[0], [song('', 1, 12)]), list(labels[1], [song('', 1, 12)]),
              list(labels[2], [song('', 1, 12)], { class: 'subscriptionPlaylist' }),
            ]);
            same(names(), [labels[1], labels[2], labels[0]]);
            check(shelf().tracks === 0 && shelf().albums === 0);
          }
          const shared = song('共用', 7, 1);
          library([shared], [list('反复收录', [shared, shared, shared]), list('也收录', [shared]),
            list('独立', [song('', 4, 1)])]);
          same(names(), ['独立', '反复收录', '也收录', '共用']);
          const other = ['podcast', 'audiobook', 'movie', 'TVShow'].map(kind => song('非音乐', 10, 0, { mediaKind: kind }));
          library([shared, ...other], [
            list('PushPlay', [shared], { description: marks[0] }), list('PushPlay', [shared], { description: marks[1] }),
            list('PushPlay', [shared]), list('无内容', []), list('别的', other), list('目录', [shared], { class: 'folderPlaylist' }),
            list('资料库', [shared], { specialKind: 'Library' }), list('音乐', [shared], { specialKind: 'Music' }),
          ]);
          same(names(), ['PushPlay', '共用']);

          // 轻查认出空歌单加歌、改名、同数替换和曲数变化。播放次数的变化留到下次选带。
          const empty = list('空', []), main = [shared];
          const T = library(main, [empty]);
          const first = probe();
          empty.rows.push(shared);
          const second = probe();
          empty.name = '改名';
          const third = probe();
          empty.persistentID = 'ff';
          const fourth = probe();
          shared.playedCount++;
          check(probe() === fourth);
          main.push(one);
          check(new Set([first, second, third, fourth, probe()]).size === 5 && columns === 0);
          T.playedCount = () => [2];
          check(read() === 'failed');
          T.playedCount = () => { main.reverse(); return [1, 2]; };
          check(read() === 'failed');
          T.playedCount = () => { empty.name += '!'; return [1, 2]; };
          check(read() === 'failed');
          T.playedCount = () => { M.running = () => false; return [1, 2]; };
          check(read() === 'launch' && probe() === 'launch');
          M.running = () => true;
          T.playedCount = () => { throw { errorNumber: -1743 }; };
          let denied = false;
          try { read(); } catch (e) { denied = e.errorNumber === -1743; }
          check(denied);

          // 三万首只取所需的列，已收在主库的歌单只查编号。
          const large = many(30000, i => song('唱片' + Math.floor(i / 10), i % 13, i % 61));
          const groups = many(20, i => list('集合' + i, large.slice(1000 * i, 1000 * i + 1000)));
          const noDuration = () => { throw Error('大库不应读歌单时长'); };
          library(large, groups.slice(0, 1));
          M.playlists.duration = noDuration;
          probe();
          library(large, groups);
          M.playlists.duration = noDuration;
          for (const entry of M.playlists) Object.defineProperty(entry.tracks, 'length', {
            get() { throw Error('取得编号后无需另查长度'); },
          });
          const before = clock(), big = shelf(), elapsed = clock() - before, readColumns = columns;
          check(big.tracks === 30000 && big.albums === 3000 && big.playlists === 20 && readColumns === 12 + groups.length);
          check(new Set(big.items.map(t => t.id)).size === big.items.length);
          columns = 0;
          check(probe() === big.signature && columns === 0);
          const probeColumns = columns;
          check(JSON.stringify(big) === read());

          // 每天轮流点当天首屏的第一张歌单或专辑。「音乐」里的其他收听与新加内容独立发生。
          const music = [], playlists = [], albums = [], days = [], picks = {};
          function addAlbum(name, plays, age) {
            const group = many(4, () => song(name, plays, age, { dateAdded: ago(plays ? 180 : 0) }));
            albums.push(group);
            music.push(...group);
          }
          function addList(name, plays, age, kind) {
            const songs = many(5, () => song('', plays, age, { dateAdded: ago(plays ? 180 : 0) }));
            music.push(...songs);
            playlists.push(list(name, songs, kind));
          }
          function listen(group) {
            for (const t of group) { t.playedCount++; t.playedDate = ago(0); }
          }
          addAlbum('青山', 13, 1); addAlbum('海风', 3, 7); addAlbum('白夜', 2, 10); addAlbum('小径', 1, 18);
          addList('清晨', 9, 2, { favorited: true }); addList('日落', 3, 8); addList('深夜', 2, 12); addList('雨声', 1, 20);
          for (let day = 1; day <= 30; day++) {
            if (day >= 7 && day <= 9) listen(albums[3]);
            if (day >= 11 && day <= 13) listen(playlists[3].rows);
            if (day === 16) addList('星光', 0, 0, { class: 'subscriptionPlaylist' });
            if (day === 21) addAlbum('海岛', 0, 0);
            if (day >= 24 && day <= 25) listen(albums[4]);
            if (day >= 27 && day <= 29) { listen(albums[2]); listen(playlists[1].rows); }
            library(music, playlists);
            const page = shelf(picks).items.slice(0, 6);
            days.push(page.map(t => t.name));
            const pick = page[day % 2 ? 0 : 3];
            if (!picks[pick.id]) picks[pick.id] = [];
            picks[pick.id].push(now);
            listen(pick.kind === 'album' ? albums.find(a => a[0].album === pick.name) :
              playlists.find(l => l.name === pick.name).rows);
            now += 86400000;
          }
          check(days.every(page => page.length === 6 && page[0] === '清晨' && page[3] === '青山'));
          check(days[6].includes('小径') && days[10].includes('雨声'));
          check(!days.flat().includes('星光') && !days.flat().includes('海岛'));
          check(days[29].includes('白夜'));
          // 同一批新内容在「音乐」里多听几次，首页仍然有位置。
          for (let n = 0; n < 4; n++) { listen(albums[4]); listen(playlists[4].rows); }
          const after = names(picks).slice(0, 6);
          check(after.includes('星光') && after.includes('海岛'));
          Date.now = clock;
          return JSON.stringify({ days, elapsed, columns: readColumns, probeColumns });
        })();
        """#
        let result = js("library.js", test)
        struct Month: Decodable { let days: [[String]], elapsed: Int, columns: Int, probeColumns: Int }
        let month = try JSONDecoder().decode(Month.self, from: Data(result.utf8))
        for i in month.days.indices where i == 0 || month.days[i] != month.days[i-1] {
            print("第 \(i+1) 天起", month.days[i].joined(separator: "、"))
        }
        precondition(month.days.count == 30 && Set(month.days).count == 7 && Set(month.days.flatMap { $0 }).count == 8)
        print("3 万首假库 \(month.elapsed) 毫秒，全读 \(month.columns) 列、轻查 \(month.probeColumns) 个曲目列")
        checkLibrarySize()
    }

    // V5。每首各一张专辑，专辑艺人 100 个汉字，检查实际传输的 UTF-8 字节数。
    private func checkLibrarySize() {
        let output = js("library.js", #"""
            const ids = Array.from({ length: 50000 }, (_, i) => (i + 1).toString(16));
            const T = { length: ids.length, persistentID: () => ids, album: () => ids.map(id => '专辑' + id),
              albumArtist: () => ids.map(() => ''), artist: () => ids.map(() => '甲'.repeat(100)),
              dateAdded: () => ids.map((_, i) => new Date(i)) };
            M.libraryPlaylists = [{ tracks: T }];
            const P = ids.slice(0, 1000).map(id => ({
              persistentID: () => id, tracks: { persistentID: () => [id, id] },
            }));
            P.whose = ({ persistentID }) => [P[parseInt(persistentID, 16) - 1]];
            P.persistentID = () => P.map(p => p.persistentID());
            P.name = () => P.map(() => '甲');
            P.class = () => P.map(() => 'userPlaylist');
            P.specialKind = () => P.map(() => 'none');
            M.playlists = P;
            run(marks);
        """#)
        let bytes = output.utf8.count
        precondition(bytes <= MusicScripts.limit && !output.contains(#""sub":"#))
        let shelf = Shelf.decode(Data(output.utf8))
        precondition(shelf?.items.count == 51_000 && shelf?.items.last?.artist == String(repeating: "甲", count: 100))
        print("5 万张长艺人名单曲加 1000 歌单，脚本返回 \(bytes) 字节")
    }

    func checkScripts() {
        js("library.js", #"""
            const n = 360, a = 480;
            const P = Array.from({length:n+4}, (_, i) => ({
              persistentID: () => (i+1).toString(16),
              description: () => marks[i] || '',
              tracks: {length: i === 2 ? 0 : i+1},
            }));
            P.whose = ({ persistentID }) => P.filter(p => p.persistentID() === persistentID);
            P.name = () => P.map((_,i) => i<4 ? 'PushPlay' : '🎶'.repeat(120));
            P.persistentID = () => P.map((_,i) => (i+1).toString(16));
            P.class = () => P.map((_,i) => i === 4 ? 'folderPlaylist' : 'userPlaylist');
            P.specialKind = () => P.map(() => 'none');
            M.playlists = P; M.libraryPlaylists = [];
            check(JSON.parse(run(marks)).items.length === n);
            const data = Array.from({length:a}, (_,i) => i);
            M.libraryPlaylists.push({ tracks: {
              album: () => data.map(i => i<4 ? '同名' : '专辑' + i),
              artist: () => data.map(i => '歌手' + i),
              albumArtist: () => data.map(i => i===2 || i===3 ? '合辑' : ''),
              dateAdded: () => data.map(i => new Date(i)),
              persistentID: () => data.map(i => (i+1).toString(16))
            }});
            const {items,playlists,albums} = JSON.parse(run(marks));
            check(playlists === n && albums === a-1 && items.length === n+a-1);
            check(items[0].name === 'PushPlay' && items[0].count === 4 && items[3].name === '专辑479');
            check(items.filter(i => i.name === '同名').length === 3);
            check(new Set(items.map(i => i.id)).size === items.length);
            M.libraryPlaylists[0].tracks.album = () => []; check(run(marks) === 'failed');
            M.libraryPlaylists = []; P[3].description = () => { throw {errorNumber:-1744} };
            let blocked = false;
            try { run(marks) } catch (e) { blocked = e.errorNumber === -1744 }
            check(blocked);
            P.length = 0; M.libraryPlaylists = []; check(JSON.parse(run(marks)).items.length === 0);
        """#)
        js("play.js", #"""
            let played = 0; permitted = () => false;
            const p = {persistentID: () => 'AB', tracks: {length:0, persistentID: () => ['1','2']}, play: () => played++};
            M.playlists = {whose: () => [p]};
            check(run(['AB']) === 'removed' && played === 0);
            p.tracks.length = 2;
            check(run(['AC']) === 'removed' && played === 0);
            check(run(['AB']) === 'cancelled' && played === 0);
            permitted = () => true;
            check(JSON.parse(run(['AB'])).tracks.length === 2 && played === 1);
            M.playlists.whose = () => []; check(run(['AB']) === 'removed' && played === 1);
            M.running = () => false; check(run(['AB']) === 'launch' && played === 1);
        """#)
        js("status.js", #"""
            let stopped = 0;
            M.playerState = () => 'playing'; M.playerPosition = () => 0;
            M.currentTrack = {persistentID: () => 'A'};
            M.currentPlaylist = {persistentID: () => 'AB'};
            M.stop = () => stopped++;
            check(JSON.parse(run([])).position === 0);
            check(JSON.parse(run(['verify'])).track === 'A' && stopped === 0);
            run(['AB','B']); run(['AC','A']); check(stopped === 0);
            run(['AB','A']); check(stopped === 1);
            M.playerState = () => 'paused'; run(['AB','A']);
            M.playerState = () => 'rewinding'; check(JSON.parse(run([])).state === 'playing');
            M.currentTrack.persistentID = () => { throw {errorNumber:-1743} };
            let blocked = false;
            try { run([]) } catch (e) { blocked = e.errorNumber === -1743 }
            check(blocked);
            M.running = () => false; run(['AB','A']); check(stopped === 1);
        """#)
    }

    func checkRunner() {
        let runner = MusicScripts(tool: URL(fileURLWithPath: "/bin/sh"))
        func run(_ body: String, timeout: TimeInterval = 2) -> MusicScripts.Result {
            runner.run(["-c", body], timeout: timeout)
        }
        let test = run("head -c 500000 /dev/zero >&2; head -c 500000 /dev/zero")
        precondition(test.ok && test.out.utf8.count == 500000)
        precondition(run("echo 'private (-1743)' >&2; exit 1").out == "denied")
        precondition(run("echo 'private (-1712)' >&2; exit 1").out == "timeout")
        precondition(run("echo 'private' >&2; exit 1").out == "failed")
        let before = Date()
        precondition(run("trap '' TERM; while true; do :; done", timeout: 0.1).out == "timeout")
        precondition(Date().timeIntervalSince(before) < 1.5)
        let exact = run("head -c \(MusicScripts.limit) /dev/zero; echo", timeout: 8)
        precondition(exact.ok && exact.out.utf8.count == MusicScripts.limit)
        let overflow = run("head -c \(MusicScripts.limit + 1) /dev/zero", timeout: 8)
        precondition(!overflow.ok && overflow.out == "tooLarge")
        let token = runner.change()
        runner.change()
        precondition(runner.run(["-c", "echo stale"], timeout: 1, kind: .play, revision: token).out == "cancelled")
        runner.close(final: true)
        precondition(run("echo stale").out == "cancelled")
    }

    private func fake(_ app: MusicApp? = nil) -> Music {
        let service = app ?? MusicApp(url: { tool }, running: { true }, open: { _,_ in fatalError() })
        return Music(resources: root, app: service, runner: MusicScripts(tool: tool), cache: dir.appendingPathComponent("cache"))
    }

    func checkApp() throws {
        var opens = 0
        let absent = fake(MusicApp(url: { nil }, running: { false }, open: { _,_ in fatalError() }))
        precondition(!absent.isInstalled)
        absent.library(wakeIfNeeded: false) { reason, ok in precondition(!ok && reason == "missing") }
        absent.librarySignature { precondition($0 == nil) }
        absent.library { reason, ok in precondition(!ok && reason == "missing") }
        var offline = false
        absent.playback { info in precondition(info?.state == .stopped); offline = true }
        waitFor { offline }
        for reason in ["launch", "timeout"] {
            var replies = 0
            let backend = fake(MusicApp(url: { tool }, running: { false }, open: { _, done in
                opens += 1
                if reason == "launch" { done(false) }
            }, timeout: 0.12))
            for _ in 1...3 { backend.library { why, ok in precondition(!ok && why == reason); replies += 1 } }
            waitFor { replies == 3 }
        }
        precondition(opens == 2)
        var didOpen: (@MainActor @Sendable (Bool) -> Void)?
        let startup = fake(MusicApp(url: { tool }, running: { false }, open: { _, done in didOpen = done }))
        var replies = 0, closed = false
        startup.library { status, ok in precondition(!ok && status == "cancelled"); replies += 1 }
        startup.play("pl-AB") { status, ok in precondition(!ok && status == "cancelled"); replies += 1 }
        startup.hush { closed = true }
        didOpen?(false)
        waitFor { closed }
        precondition(replies == 2)
        let music = fake()
        for id in ["pl-", "aa-1", "pl-１", "pl-aaa/..", "al-" + String(repeating: "0", count: 33)] {
            precondition(!Music.valid(id))
        }
        var libraryOK = false
        music.library { text, ok in precondition(ok && text == #"{"items":[]}"#); libraryOK = true }
        waitFor { libraryOK }
        let choices = Data(#"{"pl-B":[120,180]}"#.utf8)
        libraryOK = false
        music.library(picks: choices, wakeIfNeeded: false) { _, ok in libraryOK = ok }
        waitFor { libraryOK }
        let received = try Data(contentsOf: dir.appendingPathComponent("picked"))
        precondition(choices == received)
        var checks = 0
        music.librarySignature { stamp in precondition(stamp == "36/2/3"); checks += 1 }
        waitFor { checks == 1 }
        try Data().write(to: dir.appendingPathComponent("slowProbe"))
        music.librarySignature { stamp in precondition(stamp == nil); checks += 1 }
        waitFor { FileManager.default.fileExists(atPath: dir.appendingPathComponent("probing").path) }
        music.cancelLibrary()
        waitFor { checks == 2 }
        var answers = 0
        for i in 1...1000 { music.art("al-\(i)") { _ in answers += 1 } }
        waitFor { answers == 1000 }
        func requests() -> [Substring] { try! String(contentsOf: dir.appendingPathComponent("requests"), encoding: .utf8).split(separator: "\n") }
        let ids = requests()
        precondition(ids.count == 7 && ids.last == "al-1000")
        func checkCover(_ id: String, absent: Bool = false) {
            var got = false
            music.art(id) { result in
                let image = result.image
                precondition(Thread.isMainThread)
                if absent { precondition(image == nil) }
                else { precondition(image?.width == 256 && image?.height == 128) }
                got = true
            }
            waitFor { got }
        }
        checkCover("al-1000")
        precondition(requests().count == 7)
        let cache = dir.appendingPathComponent("cache/al-1000")
        let stored = CGImageSourceCreateWithURL(cache as CFURL, nil)!
        precondition(CGImageSourceCreateImageAtIndex(stored, 0, nil)?.width == 256)
        try Data("bad".utf8).write(to: cache, options: .atomic)
        checkCover("al-1000")
        precondition(requests().count == 8)
        checkCover("pl-BAD", absent: true)
        checkCover("pl-BAD", absent: true)
        precondition(requests().count == 9)
        music.art("../../file") { precondition($0.image == nil) }
        music.command("stop") { precondition($0 == "controlFailed") }
        var controls = 0
        for control in ["next track", "previous track", "playpause"] {
            music.command(control) { precondition($0 == nil); controls += 1 }
        }
        waitFor { controls == 3 }
        let pending = dir.appendingPathComponent("pending")
        music.art("pl-ABC") { precondition($0.image == nil) }
        waitFor { FileManager.default.fileExists(atPath: pending.path) }
        var canceled = 0
        for _ in 0..<6 { music.art("pl-9") { precondition($0.image == nil); canceled += 1 } }
        music.cancelArt()
        precondition(canceled == 6 && requests().last == "pl-ABC")
        let scratch = try! String(contentsOf: pending, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        var left = false
        music.hush { left = true }
        waitFor { left }
        precondition(!FileManager.default.fileExists(atPath: URL(fileURLWithPath: scratch).deletingLastPathComponent().path))
    }

    func checkArtwork() throws {
        let fm = FileManager.default, player = fake(), cache = dir.appendingPathComponent("cache")
        let file = cache.appendingPathComponent("pl-CAF")
        let none = dir.appendingPathComponent("missingArt"), failure = dir.appendingPathComponent("failedArt")
        let keep = cache.appendingPathComponent("other")
        try Data().write(to: keep)
        for i in 1...3 {
            let old = cache.appendingPathComponent("al-FA" + String(i))
            try Data().write(to: old)
            let handle = try FileHandle(forWritingTo: old)
            try handle.truncate(atOffset: 12_000_000)
            try handle.close()
        }
        func art(_ refresh: Bool = false) -> CoverResult {
            var value: CoverResult?
            player.art("pl-CAF", refresh: refresh) { value = $0 }
            waitFor { value != nil }
            return value!
        }
        precondition(art().image != nil)
        let attr = try fm.attributesOfItem(atPath: file.path)
        precondition(attr[.posixPermissions] as? Int == 0o600)
        let files = try fm.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)
        let bytes = try files.reduce(0) { $0 + (try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
        precondition(bytes <= 32 * 1024 * 1024)
        try Data().write(to: failure)
        precondition(art(true).image != nil && fm.fileExists(atPath: file.path))
        try fm.removeItem(at: failure)
        try Data().write(to: none)
        precondition(art().image != nil)
        guard case .absent = art(true) else { throw Failure("手刷未移除已撤下的封面") }
        precondition(!fm.fileExists(atPath: file.path))
        try fm.removeItem(at: none)
        precondition(art().image == nil && art(true).image != nil)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3601)], ofItemAtPath: file.path)
        try Data().write(to: none)
        precondition(art().image == nil && !fm.fileExists(atPath: file.path))
        try fm.removeItem(at: none)
        precondition(art(true).image != nil)
        player.clearArt()
        var done = false
        player.hush { done = true }
        waitFor { done }
        let left = try fm.contentsOfDirectory(atPath: cache.path)
        precondition(left == ["other"])
        let outside = dir.appendingPathComponent("outside")
        try fm.moveItem(at: cache, to: outside)
        try fm.createSymbolicLink(at: cache, withDestinationURL: outside)
        try Data().write(to: file)
        let another = fake()
        another.clearArt()
        done = false
        another.hush { done = true }
        waitFor { done }
        precondition(fm.fileExists(atPath: file.path))
        print("V3 32 MiB 淘汰、仅清编号缩图、临时失败保留、确认无图清旧缓存、手刷重取通过")
    }

    func checkOwnership() throws {
        let stopped = dir.appendingPathComponent("stopped")
        let current = dir.appendingPathComponent("current")
        func stops() -> String { (try? String(contentsOf: stopped, encoding: .utf8)) ?? "" }
        let watching = fake()
        let owner = MusicQueue(playlist: "AB", tracks: ["A", "B"])
        precondition(owner.owns(Playback(state: .playing, track: "A")) == nil)
        precondition(owner.owns(Playback(state: .playing, playlist: "AB")) == nil)
        precondition(owner.owns(Playback(state: .paused, playlist: "AB", track: "B")) == true)
        var reads = 0
        try #"{"state":"stopped"}"#.write(to: current, atomically: true, encoding: .utf8)
        for _ in 0..<1000 { watching.playback { _ in reads += 1 } }
        waitFor { reads == 1000 }
        let attempts = try String(contentsOf: dir.appendingPathComponent("checks"), encoding: .utf8)
        precondition(attempts.split(separator: "\n").count == 2)
        let denied = dir.appendingPathComponent("denied")
        try Data().write(to: denied)
        var rejected = false
        watching.playback { info in precondition(info == nil && watching.playbackError == "denied"); rejected = true }
        waitFor { rejected }
        try FileManager.default.removeItem(at: denied)
        let stalled = dir.appendingPathComponent("stalled")
        try Data().write(to: stalled)
        var changed = false, stale = false
        watching.playback { info in precondition(info == nil); stale = true }
        waitFor { FileManager.default.fileExists(atPath: dir.appendingPathComponent("querying").path) }
        let now = Date()
        watching.play("pl-AB") { _, ok in precondition(ok); changed = true }
        waitFor { stale && changed }
        precondition(Date().timeIntervalSince(now) < 2)
        try FileManager.default.removeItem(at: stalled)
        for (id, list, track, owned) in [("pl-AB","AB","A",true), ("al-CD","AA","B",true),
                                          ("pl-AB","AC","A",false), ("pl-AB","AB","E",false)] {
            let music = fake()
            var started = false, checked = false, ended = false
            try #"{"state":"playing","playlist":"\#(list)","track":"\#(track)","position":0}"#.write(to: current, atomically: true, encoding: .utf8)
            music.play(id) { _, ok in precondition(ok); started = true }
            waitFor { started }
            music.playback { info in precondition(info?.owned == owned); checked = true }
            waitFor { checked }
            let before = stops()
            music.hush { ended = true }
            waitFor { ended }
            precondition(stops() == before + (owned ? "\(list)/\(track)\n" : ""))
        }
        for id in ["pl-DE","pl-FE","pl-AB"] {
            let music = fake(), before = stops()
            var started = false, ended = false
            try #"{"state":"playing","playlist":"AB","track":"A"}"#.write(to: current, atomically: true, encoding: .utf8)
            music.play(id) { reason, ok in
                precondition(id == "pl-AB" ? ok : !ok && reason == (id == "pl-DE" ? "removed" : "failed"))
                if ok { music.disown() }
                started = true
            }
            waitFor { started }
            music.hush { ended = true }
            waitFor { ended }
            precondition(stops() == before)
        }
        let cancelled = fake(), before = stops()
        var ran = false, ended = false
        cancelled.play("pl-AB") { _, ok in precondition(ok); ran = true }
        waitFor { ran }
        cancelled.cancelPlay()
        cancelled.hush { ended = true }
        waitFor { ended }
        precondition(stops() == before + "AB/A\n")
        let swapping = fake()
        var replies = 0
        swapping.play("al-FF") { reason, ok in precondition(!ok && reason == "cancelled"); replies += 1 }
        waitFor { FileManager.default.fileExists(atPath: dir.appendingPathComponent("preparing").path) }
        swapping.play("pl-AB") { _, ok in precondition(ok); replies += 1 }
        waitFor { replies == 2 }
        try #"{"state":"paused","playlist":"AB","track":"A"}"#.write(to: current, atomically: true, encoding: .utf8)
        ended = false
        swapping.hush { ended = true }
        waitFor { ended }
        precondition(stops() == before + "AB/A\n")
        let loading = fake()
        try #"{"state":"playing","playlist":"EE","track":"A","position":0}"#.write(to: current, atomically: true, encoding: .utf8)
        loading.play("pl-EE") { _, ok in precondition(!ok) }
        waitFor { FileManager.default.fileExists(atPath: dir.appendingPathComponent("inflight").path) }
        ended = false
        loading.hush { ended = true }
        waitFor { ended }
        precondition(stops() == before + "AB/A\nEE/A\n")
    }
}

// 在同一次检查里分别记录三种时序，任一失败都要拦下。
@MainActor func checkHandoff(_ directory: URL) throws {
    let tests = MusicChecks(dir: directory)
    try tests.prepare()
    try tests.handoff()
}

private extension MusicChecks {
    func handoff() throws {
        let mistake = js("status.js", #"""
            let list = 'AA', count = 0;
            M.playerState = () => 'playing';
            M.currentPlaylist = {persistentID: () => list};
            M.currentTrack = {persistentID: () => { list = 'BB'; return 'B'; }};
            M.stop = () => count++;
            run(['AA', 'B']);
            count;
            """#)
        js("status.js", #"""
            let stops = 0;
            M.stop = () => stops++;
            for (let change = 1; change <= 8; change++) {
              let n = 0;
              M.playerState = () => { n++; return 'playing'; };
              M.currentPlaylist = {persistentID: () => ++n > change ? 'BB' : 'AA'};
              M.currentTrack = {persistentID: () => { n++; return 'B'; }};
              run(['AA','B']);
              check(stops === 0);
            }
            M.currentPlaylist = {persistentID: () => 'AA'};
            for (let change = 1; change <= 2; change++) {
              let n = 0;
              M.currentTrack = {persistentID: () => ++n > change ? 'C' : 'B'};
              run(['AA','B']);
              check(stops === 0);
            }
            M.currentTrack = {persistentID: () => undefined};
            run(['AA','B']); check(stops === 0);
            M.currentTrack = {persistentID: () => 'B'};
            run(['AA','B']); check(stops === 1);
            """#)
        let current = dir.appendingPathComponent("current")
        let stopped = dir.appendingPathComponent("stopped")
        func stops() -> String { (try? String(contentsOf: stopped, encoding: .utf8)) ?? "" }
        try #"{"state":"playing","playlist":"EE","track":"A","position":0}"#.write(to: current, atomically: true, encoding: .utf8)
        let player = fake()
        player.play("pl-EE") { _, ok in precondition(!ok) }
        waitFor { FileManager.default.fileExists(atPath: dir.appendingPathComponent("inflight").path) }
        let begin = Date()
        var ended = false
        player.hush { ended = true }
        waitFor { ended }
        let duration = Date().timeIntervalSince(begin)
        let received = stops() == "EE/A\n"
        func load(_ seconds: Double) -> Bool {
            let f = Fixture()
            f.app.playback.setVisible(true)
            f.music.holdPlay = true
            f.app.playback.play(TapeItem(id: "pl-A", kind: .playlist, name: "甲", artist: ""))
            f.clock.advance(seconds)
            f.music.info?.owned = false
            f.music.playAnswers[0]("playlist", true)
            f.clock.advance(0.2)
            precondition(!f.audio.active)
            f.music.info?.owned = true
            f.clock.advance(0.6)
            return f.music.disowned == 0 && f.audio.active
        }
        let fast = load(0.1), slow = load(2)
        try checkExitWindows()
        checkGrace()
        print("M5 别盘同曲误停 \(mistake) 次，M6 等 900 毫秒回执停歌 \(received)，退出 \(Int(duration * 1000)) 毫秒，M7 快慢接管 \(fast)/\(slow)")
        if mistake != "0" || !received || !fast || !slow { throw Failure("播放交接复现失败") }
    }

    private func checkExitWindows() throws {
        // 只执行无播放器引用的握手函数，核实真实脚本宿主的两条管道。
        let source = code("play.js")
        let gate = String(source[source.range(of: "function permitted()")!.lowerBound...])
        precondition(!gate.contains("Application") && !gate.contains("Music"))
        let ok = MusicScripts().run(["-l", "JavaScript", "-e", gate,
                                     "-e", "function run() { return String(permitted()); }"],
                                    timeout: 3, kind: .play, revision: 0)
        precondition(ok.ok && ok.out == "true")
        let current = dir.appendingPathComponent("current")
        func read(_ name: String) -> String { (try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)) ?? "" }
        for (id, marker) in [("DD","beforePlay"), ("EF","overdue"), ("EE","inflight")] {
            let player = fake(), stopped = read("stopped")
            let file = dir.appendingPathComponent(marker)
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            try #"{"state":"playing","playlist":"\#(id)","track":"A"}"#.write(to: current, atomically: true, encoding: .utf8)
            player.play("pl-" + id) { _, ok in precondition(!ok) }
            waitFor { !read(marker).isEmpty }
            if id == "EE" {
                try #"{"state":"playing","playlist":"BC","track":"A"}"#.write(to: current, atomically: true, encoding: .utf8)
            }
            let start = Date()
            var done = false
            player.hush { done = true }
            waitFor { done }
            let delay = -start.timeIntervalSinceNow
            precondition(delay < 3 && stopped == read("stopped") && !read("played").contains("DD"))
            print("M6 \(marker) 退出 \(Int(delay*1000)) 毫秒，未误停")
        }
    }

    private func checkGrace() {
        for changed in [false,true] {
            let f = Fixture()
            f.app.playback.setVisible(true)
            f.music.holdPlay = true
            f.app.playback.play(TapeItem(id: "pl-1", kind: .playlist, name: "甲", artist: ""))
            f.clock.advance(2)
            f.app.playback.suspend(true)
            f.clock.advance(30)
            f.music.info?.owned = false
            f.music.playAnswers[0]("playlist", true)
            f.clock.advance(30)
            f.app.playback.suspend(false)
            f.clock.advance(0.1)
            precondition(!f.audio.active && f.music.disowned == 0)
            if !changed { f.music.info?.owned = true }
            f.clock.advance(1.8)
            precondition(f.music.disowned == (changed ? 1 : 0) && f.audio.active != changed)
        }
    }

}


private extension CoverResult {
    var image: CGImage? {
        if case .image(let cover) = self { return cover }
        return nil
    }
}
