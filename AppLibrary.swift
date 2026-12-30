// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit

struct Shelf: Codable {
    struct Tape: Codable {
        let id, kind: String
        let name, artist: String?
        let count: Int?

        // 旧缓存把艺人或曲数写进 sub。读时兼容，重写时只保留标准字段。
        private enum Field: String, CodingKey { case id, kind, name, artist, count, sub }
        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Field.self)
            id = try fields.decode(String.self, forKey: .id)
            kind = try fields.decode(String.self, forKey: .kind)
            name = try fields.decodeIfPresent(String.self, forKey: .name)
            let sub = try fields.decodeIfPresent(String.self, forKey: .sub)
            let oldCount = kind == "playlist" ? Int((sub ?? "").prefix(while: { $0.isNumber })) : nil
            count = try fields.decodeIfPresent(Int.self, forKey: .count) ?? oldCount
            artist = try fields.decodeIfPresent(String.self, forKey: .artist) ?? (oldCount == nil ? sub : nil)
        }
    }
    var items: [Tape]
    let tracks: Int?
    let signature: String?

    static func decode(_ data: Data) -> Shelf? {
        guard data.count <= MusicScripts.limit,
              var shelf = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        var seen = Set<String>()
        let valid = shelf.items.filter { entry in
            guard Music.valid(entry.id), let kind = TapeItem.Kind(rawValue: entry.kind),
                  entry.id.hasPrefix(kind == .album ? "al-" : "pl-"), (entry.count ?? 1) > 0 else { return false }
            return seen.insert(entry.id).inserted
        }
        guard !valid.isEmpty || shelf.items.allSatisfy({ $0.count == 0 }) else { return nil }
        shelf.items = valid
        return shelf
    }

    var tapes: [TapeItem] {
        items.map { entry in
            let name = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let kind: TapeItem.Kind = entry.kind == "album" ? .album : .playlist
            var artist = entry.artist ?? ""
            if kind == .playlist, let count = entry.count {
                artist = count == 1 ? L("oneSong") : L("songs").replacingOccurrences(of: "#", with: String(count))
            }
            return TapeItem(id: entry.id, kind: kind, name: name.isEmpty ? L("unknown") : name, artist: artist)
        }
    }

    // 同一次选带只补缺口。新盘没空位时借首页同类最后一格，原盘留到后页。
    mutating func keepPlaces(_ previous: [TapeItem]) {
        guard !previous.isEmpty, !items.isEmpty else { return }
        var rest = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let present = Set(rest.keys)
        let old = Set(previous.map(\.id))
        var slots = [Tape?](repeating: nil, count: items.count)
        for i in previous.indices.prefix(items.count) {
            let id = previous[i].id
            if rest[id]?.kind == items[i].kind { slots[i] = rest.removeValue(forKey: id) }
        }
        for kind in ["playlist", "album"] {
            let first = items.indices.prefix(6).filter { items[$0].kind == kind }
            let fresh = items.filter { $0.kind == kind && !old.contains($0.id) }
            // 删一盘又添一盘时直接复用旧位置，不额外挪动首页。
            if !fresh.isEmpty, !first.contains(where: { slots[$0] == nil }),
               !previous.contains(where: { $0.kind.rawValue == kind && !present.contains($0.id) }),
               let i = first.last, let moved = slots[i] {
                rest[moved.id] = moved
                slots[i] = nil
            }
            var fill = fresh + previous.compactMap { rest[$0.id] }.filter { $0.kind == kind }
            for i in slots.indices.reversed() where slots[i] == nil && items[i].kind == kind {
                slots[i] = fill.popLast()
            }
        }
        items = slots.compactMap { $0 }
    }
}

// 只存选中那盘的标识和时间。90 天内最多 128 次，不保存逐首播放记录。
struct TapePicks {
    struct Pick: Codable { let id: String, time: Int64 }
    static let cacheLimit = 16_384
    private(set) var records = [Pick]()
    private static let lifetime: Int64 = 90 * 86_400_000
    static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    init(_ data: Data? = nil, now: Int64 = now) {
        if let data, let values = try? JSONDecoder().decode([Pick].self, from: data) {
            records = Array(values.filter { Music.valid($0.id) && (now-Self.lifetime...now).contains($0.time) }
                .sorted { $0.time < $1.time }.suffix(128))
        }
    }

    mutating func append(_ id: String, at time: Int64 = now) {
        guard Music.valid(id) else { return }
        records.removeAll { !(time-Self.lifetime...time).contains($0.time) }
        if records.count >= 128 { records.removeFirst() }
        records.append(Pick(id: id, time: time))
    }

    func input(at time: Int64 = now) -> Data {
        let current = records.filter { (time-Self.lifetime...time).contains($0.time) }
        let groups = Dictionary(grouping: current, by: \.id).mapValues { $0.map(\.time) }
        return (try? JSONEncoder().encode(groups)) ?? Data("{}".utf8)
    }
}

private func cached(_ file: URL, limit: Int) -> Data? {
    let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
    guard fd >= 0 else { return nil }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, (0...limit).contains(Int(info.st_size)),
          let data = try? handle.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size else { return nil }
    return data
}

private func save<T: Encodable>(_ value: T, to file: URL, limit: Int) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.withoutEscapingSlashes]
    guard let data = try? encoder.encode(value), data.count <= limit,
          (try? data.write(to: file, options: .atomic)) != nil else { return }
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
}

@MainActor final class AppLibrary {
    private enum Read { case show, update, manual }
    private let music: MusicService, stage: StageControl, notes: AppNotices, clock: AppClock
    private let store: URL?
    private let io = DispatchQueue(label: "pushplay.shelf", qos: .utility)
    private(set) var items = [TapeItem]()
    private var closing = false, allowedArt = false, active = false, browsing = false
    private var ids = Set<String>(), page = [String](), revision = 0
    private var recheck = false
    private var picks = TapePicks(), prepared = false
    private var current: Read?, pending: Read?, generation = 0
    private var signature: String?, probing = false, expedited = false, failures = 0
    private var lastProbe = -Double.infinity
    private var watching: Bool { active && browsing && !closing }
    private var history: URL? { store?.deletingLastPathComponent().appendingPathComponent("picks.json") }
    var reading: Bool { current != nil }
    var loaded: Bool { !items.isEmpty }

    init(music: MusicService, stage: StageControl, notes: AppNotices, clock: AppClock, store: URL?) {
        self.music = music; self.stage = stage; self.notes = notes; self.clock = clock; self.store = store
    }

    func record(_ id: String) {
        guard !closing, Music.valid(id) else { return }
        picks.append(id)
        if let history { io.async { [records = picks.records] in save(records, to: history, limit: TapePicks.cacheLimit) } }
    }

    func selecting(_ value: Bool) {
        guard browsing != value else { return }
        browsing = value
        if watching { read(.show) }
        else {
            stopWatching()
            cancelArt()
            page.removeAll()
        }
    }

    func setActive(_ value: Bool) {
        guard active != value else { return }
        active = value
        if value {
            resumeArt()
            if browsing { pollLater() }
        } else {
            stopWatching()
            cancelArt()
        }
    }

    func shutdown() {
        closing = true
        stopWatching()
        current = nil
        pending = nil
        cancelArt()
    }

    private func stopWatching() {
        clock.cancel(.shelf)
        expedited = false
        if pending != .manual { pending = nil }
        guard probing || (reading && current != .manual) else { return }
        generation += 1
        music.cancelLibrary()
        probing = false
        current = nil
        if pending == .manual && !closing { pending = nil; read(.manual) }
    }

    // 通知没有具体对象，只提前核对一次。连续通知不能把定时检查一直往后推。
    func changed() {
        guard watching, !reading, !probing, !expedited, failures == 0 else { return }
        expedited = true
        schedule(max(0.18, 1 - (clock.now - lastProbe)))
    }

    private func schedule(_ delay: TimeInterval) {
        clock.after(delay, .shelf) { [weak self] in self?.probe() }
    }

    private func pollLater() {
        guard watching, !reading, !probing else { return }
        expedited = false
        schedule(min(60, 3 * Double(1 << failures)))
    }

    private func probe() {
        guard watching, !reading, !probing else { return }
        guard music.isRunning else { pollLater(); return }
        let token = generation
        lastProbe = clock.now
        probing = true
        music.librarySignature { [weak self] value in
            guard let self, token == generation, watching else { return }
            probing = false
            if let value {
                if value != signature { read(.update); return }
                failures = 0
            } else { failures = min(5, failures + 1) }
            pollLater()
        }
    }

    func refresh() { read(.manual) }

    func returnedFromSettings() {
        if watching && music.isRunning { read(.update) }
    }

    private func read(_ reason: Read) {
        guard !closing else { return }
        if reading {
            if pending != .manual { pending = reason }
            return
        }
        clock.cancel(.shelf)
        if probing { probing = false; music.cancelLibrary() }
        current = reason
        generation += 1
        let token = generation
        if !loaded && reason != .update {
            if music.isRunning { notes.show("reading", nil, .library) }
            else if reason == .manual { notes.show("starting", nil, .library) }
            else { notes.show("openToRead", "music", .library) }
        }
        guard !prepared, let store, let history else { return query(reason, token) }
        io.async { [weak self] in
            let old = cached(store, limit: MusicScripts.limit).flatMap(Shelf.decode)?.tapes
            let raw = cached(history, limit: TapePicks.cacheLimit)
            let choices = TapePicks(raw)
            if raw != nil { save(choices.records, to: history, limit: TapePicks.cacheLimit) }
            DispatchQueue.main.async { [weak self] in
                guard let self, token == generation, !closing else { return }
                prepared = true
                picks = choices
                if let old, !old.isEmpty {
                    allowedArt = !music.isRunning
                    install(old)
                    notes.clear(.library)
                }
                query(reason, token)
            }
        }
    }

    private func query(_ reason: Read, _ token: Int) {
        music.library(picks: picks.input(), wakeIfNeeded: reason == .manual) { [weak self] result, ok in
            guard let self, !closing, token == generation else { return }
            let previous = reason == .show || !browsing ? [] : items
            io.async { [weak self, store] in
                let tooLarge = ok && result.utf8.count > MusicScripts.limit
                var shelf = ok && !tooLarge ? Shelf.decode(Data(result.utf8)) : nil
                shelf?.keepPlaces(previous)
                if let store, let shelf { save(shelf, to: store, limit: MusicScripts.limit) }
                let tapes = shelf?.tapes
                let stamp = shelf?.signature
                let empty = (shelf?.tracks ?? 0) > 0 ? "noTapes" : "empty"
                let error = !ok ? result : tooLarge ? "tooLarge" : "readFailed"
                DispatchQueue.main.async { [weak self] in
                    guard let self, !closing, token == generation else { return }
                    finish(reason, tapes, stamp, empty, error: error)
                }
            }
        }
    }

    private func finish(_ reason: Read, _ tapes: [TapeItem]?, _ stamp: String?, _ empty: String, error: String) {
        current = nil
        defer {
            if let next = pending { pending = nil; read(next) }
            else { pollLater() }
        }
        if let tapes {
            failures = 0
            signature = stamp
            let retryArt = !allowedArt
            allowedArt = true
            if !loaded || !items.elementsEqual(tapes, by: { $0.id == $1.id && $0.name == $1.name && $0.artist == $1.artist }) {
                install(tapes, recheck: reason == .manual)
            } else if reason == .manual {
                stage.setLibrary(items, recheck: true)
            } else if retryArt { resumeArt() }
            if loaded { notes.clear(.library) }
            else { notes.show(empty, "music", .library) }
            log("资料库上架 \(items.count) 盘")
        } else {
            if error == "denied" { allowedArt = false; cancelArt() }
            if error != "launch" { failures = min(5, failures + 1) }
            guard reason == .manual || (reason == .show && !loaded) else { return }
            if !loaded { stage.setLibrary([]) }
            switch error {
            case "denied": notes.show(error, "automation", .library)
            case "launch" where reason != .manual: notes.show("openToRead", "music", .library)
            case "tooLarge": notes.show(error, "ok", .library)
            case "launch", "missing": notes.show(error, "retry", .library)
            case "timeout": notes.show("readTimeout", "retry", .library)
            default: notes.show("readFailed", "retry", .library)
            }
        }
    }

    private func install(_ tapes: [TapeItem], recheck: Bool = false) {
        items = tapes
        ids = Set(items.map(\.id))
        stage.setLibrary(items, recheck: recheck)
    }

    private func cancelArt() {
        revision += 1
        clock.cancel(.cover)
        music.cancelArt()
    }

    func clearArt() {
        page.removeAll()
        cancelArt()
        music.clearArt()
    }

    // 以舞台接受名单的时刻为准，每次落页只处理一批。
    func request(_ request: CoverPage) {
        cancelArt()
        var seen = Set<String>()
        recheck = request.recheck
        let wanted = recheck ? request.visible : request.missing
        page = wanted.prefix(7).filter { ids.contains($0) && seen.insert($0).inserted }
        resumeArt()
    }

    private func resumeArt() {
        guard watching, allowedArt, !page.isEmpty else { return }
        let token = revision
        clock.after(0.085, .cover) { [weak self] in self?.fetch(token) }
    }

    private func fetch(_ token: Int) {
        guard token == revision, let id = page.first else { return }
        music.art(id, refresh: recheck) { [weak self] result in
            guard let self, token == revision else { return }
            page.removeFirst()
            switch result {
            case .image(let cover): stage.setCover(cover, for: id)
            case .absent: stage.setCover(nil, for: id)
            case .failed: break
            }
            fetch(token)
        }
    }
}
