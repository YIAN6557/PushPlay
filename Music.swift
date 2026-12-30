// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit
import ImageIO
import Synchronization

struct Playback: Decodable {
    enum State: String, Decodable { case playing, paused, stopped, failed }
    let state: State
    var title: String?, artist: String?, position: Double?
    var playlist: String?, track: String?, owned: Bool?
}

// 同一首歌可能在多个歌单，歌单也可能被编辑。两项都对得上才认领。
struct MusicQueue: Decodable {
    let playlist: String, tracks: Set<String>

    func owns(_ info: Playback) -> Bool? {
        guard info.state == .playing || info.state == .paused else { return nil }
        if let id = info.playlist, !id.isEmpty, id != playlist { return false }
        if let id = info.track, !id.isEmpty, !tracks.contains(id) { return false }
        guard info.playlist == playlist, let track = info.track, !track.isEmpty else { return nil }
        return true
    }
}

struct MusicApp {
    var url = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") }
    var running: @Sendable () -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty }
    var open: (URL, @escaping @MainActor @Sendable (Bool) -> Void) -> Void = { url, done in
        let c = NSWorkspace.OpenConfiguration(); c.activates = false; c.hides = true; c.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: c) { app, error in
            let ok = app != nil && error == nil
            DispatchQueue.main.async { done(ok) }
        }
    }
    var timeout: TimeInterval = 10
}

/// 播放和查状态依序进行。读库和取封面不阻塞控制。
@MainActor final class Music {
    private let queue = DispatchQueue(label: "pushplay.music")
    private let libraryQueue = DispatchQueue(label: "pushplay.library")
    private let artQueue = DispatchQueue(label: "pushplay.art")
    private let runner: MusicScripts, app: MusicApp
    private let scripts: URL, directory: URL, marks: [String]
    private let running: @Sendable () -> Bool
    private let owner = Mutex<MusicQueue?>(nil)
    private let cache: Mutex<ArtworkCache>
    private var waking: [@MainActor @Sendable (String?) -> Void] = []
    private var launch = 0, closing = false
    private var covers: [(String, Bool, @MainActor @Sendable (CoverResult) -> Void)] = []
    private var fetching = false, checking = false
    private var nextCheck: (@MainActor @Sendable (Playback?) -> Void)?
    private(set) var playbackError: String?
    var isInstalled: Bool { app.url() != nil }
    var isRunning: Bool { app.running() }

    init(resources: URL, app: MusicApp = MusicApp(), runner: MusicScripts = MusicScripts(), cache: URL? = nil) {
        self.app = app; self.runner = runner
        scripts = resources.appendingPathComponent("music")
        directory = cache?.deletingLastPathComponent() ?? URL.applicationSupportDirectory.appendingPathComponent("PushPlay")
        self.cache = Mutex(ArtworkCache(folder: cache ?? URL.cachesDirectory.appendingPathComponent("PushPlay/art256")))
        running = app.running
        marks = playlistMarks
    }

    nonisolated private func script(_ name: String, _ args: [String] = [], timeout: TimeInterval,
                        kind: MusicScripts.Kind = .read, revision: Int? = nil, input: Data? = nil) -> MusicScripts.Result {
        let lang = name.hasSuffix(".js") ? ["-l", "JavaScript"] : []
        return runner.run(lang + [scripts.appendingPathComponent(name).path] + args,
                          timeout: timeout, kind: kind, revision: revision, input: input)
    }

    // 不抢焦点。启动回调遗漏或迟到时，不能卡住读库或重复放歌。
    private func wake(_ done: @escaping @MainActor @Sendable (String?) -> Void) {
        if closing { return done("cancelled") }
        if !waking.isEmpty { waking.append(done); return }
        if isRunning { return done(nil) }
        guard let url = app.url() else { return done("missing") }
        launch += 1
        let token = launch
        waking.append(done)
        let finish: @MainActor @Sendable (String?) -> Void = { [weak self] error in
            guard let self, launch == token, !waking.isEmpty else { return }
            let pending = waking; waking.removeAll()
            pending.forEach { $0(error) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + app.timeout) { finish("timeout") }
        app.open(url) { [weak self] opened in
            DispatchQueue.main.asyncAfter(deadline: .now() + (opened ? 1.5 : 0)) { [weak self] in
                finish(opened && self?.isRunning == true ? nil : "launch")
            }
        }
    }

    func library(picks: Data = Data("{}".utf8), wakeIfNeeded: Bool = true, _ done: @escaping @MainActor @Sendable (String, Bool) -> Void) {
        let token = wakeIfNeeded ? nil : runner.shelf
        let read: @MainActor @Sendable (String?) -> Void = { [self] (error: String?) in
            if let error { return done(error, false) }
            libraryQueue.async { [self] in
                let r = script("library.js", marks + ["read"], timeout: 35, kind: wakeIfNeeded ? .read : .shelf,
                               revision: token, input: picks)
                DispatchQueue.main.async { done(r.out, r.ok) }
            }
        }
        if wakeIfNeeded { wake(read) }
        else { read(isRunning ? nil : isInstalled ? "launch" : "missing") }
    }

    func librarySignature(_ done: @escaping @MainActor @Sendable (String?) -> Void) {
        guard !closing, isRunning else { return done(nil) }
        let token = runner.shelf
        libraryQueue.async { [self] in
            let r = script("library.js", marks + ["probe"], timeout: 2, kind: .shelf, revision: token)
            DispatchQueue.main.async { done(r.ok && !r.out.isEmpty ? r.out : nil) }
        }
    }

    func cancelLibrary() { runner.cancelShelf() }

    nonisolated static func valid(_ id: String) -> Bool {
        (4...35).contains(id.utf8.count) && (id.hasPrefix("pl-") || id.hasPrefix("al-")) &&
            id.utf8.dropFirst(3).allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
    }

    func play(_ id: String, _ done: @escaping @MainActor @Sendable (String, Bool) -> Void) {
        guard Self.valid(id) else { return done("removed", false) }
        let token = runner.change()
        wake { [self] error in
            guard runner.selection == token else { return done("cancelled", false) }
            if let error { return done(error, false) }
            queue.async { [self] in
                let result = start(id, token)
                DispatchQueue.main.async { [self] in
                    if closing || runner.selection != token { done("cancelled", false) }
                    else { done(result.out, result.ok) }
                }
            }
        }
    }

    nonisolated private func start(_ id: String, _ token: Int) -> MusicScripts.Result {
        dispatchPrecondition(condition: .onQueue(queue))
        let album = id.hasPrefix("al-")
        var target = String(id.dropFirst(3))
        if album {
            let r = MusicAlbum.prepare(id: id, marks: marks, scripts: scripts, runner: runner,
                                       token: token, directory: directory)
            guard r.ok else { return r }
            guard Self.valid("pl-" + r.out) else { return ("failed", false) }
            target = r.out
        }
        let r = script("play.js", [target], timeout: 8, kind: .play, revision: token)
        guard r.ok else { return r }
        guard let receipt = try? JSONDecoder().decode(MusicQueue.self, from: Data(r.out.utf8)),
              receipt.playlist == target, !receipt.tracks.isEmpty,
              receipt.tracks.allSatisfy({ Self.valid("al-" + $0) }) else { return ("failed", false) }
        owner.withLock { $0 = receipt }
        return (album ? "album" : "playlist", true)
    }

    func command(_ line: String, _ done: @escaping @MainActor @Sendable (String?) -> Void) {
        guard ["playpause", "previous track", "next track"].contains(line) else { return done("controlFailed") }
        let token = runner.selection
        wake { [self] error in
            if let error { return done(error) }
            queue.async { [self] in
                let r = runner.run(["-e", "tell application \"Music\" to \(line)"], timeout: 4, revision: token)
                DispatchQueue.main.async { done(r.ok ? nil : r.out) }
            }
        }
    }

    // 退出复核不跟选盘编号走，换盘可以直接取消其余旧查询。
    nonisolated private func status(revision: Int? = nil) -> (Playback?, String?) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard running() else { return (Playback(state: .stopped), nil) }
        let ending = revision == nil
        let r = script("status.js", ending ? ["verify"] : [], timeout: ending ? 0.55 : 3,
                       kind: ending ? .ending : .status, revision: revision)
        guard r.ok else { return (nil, r.out == "cancelled" ? nil : r.out) }
        guard var info = try? JSONDecoder().decode(Playback.self, from: Data(r.out.utf8)) else { return (nil, "failed") }
        info.owned = owner.withLock { $0?.owns(info) }
        return (info, nil)
    }

    func playback(_ done: @escaping @MainActor @Sendable (Playback?) -> Void) {
        playbackError = nil
        guard !closing else { return done(nil) }
        if checking {
            let old = nextCheck; nextCheck = done
            old?(nil)
            return
        }
        checking = true
        let token = runner.selection
        queue.async { [self] in
            let (info, error) = status(revision: token)
            DispatchQueue.main.async { [self] in
                checking = false
                if let next = nextCheck { nextCheck = nil; playback(next) }
                guard !closing, runner.selection == token else { return done(nil) }
                playbackError = error
                done(info)
            }
        }
    }

    func disown() {
        runner.change()
        queue.async { [self] in owner.withLock { $0 = nil } }
    }

    // 进度还在零也要停止，避免退出后云端歌曲才响。取不到身份时保留用户的播放。
    nonisolated private func stopOwned(revision: Int? = nil) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard owner.withLock({ $0 != nil }) else { return }
        defer { owner.withLock { $0 = nil } }
        guard let info = status().0, info.owned == true, info.state == .playing,
              let playlist = info.playlist, let track = info.track else { return }
        _ = script("status.js", [playlist, track], timeout: 0.55, kind: .ending, revision: revision)
    }

    func cancelPlay() {
        let token = runner.change()
        queue.async { [self] in stopOwned(revision: token) }
    }

    func hush(_ done: @escaping @MainActor @Sendable () -> Void = {}) {
        closing = true
        runner.close(final: false)
        let pending = waking; waking.removeAll()
        pending.forEach { $0("cancelled") }
        playbackError = nil
        nextCheck?(nil); nextCheck = nil
        cancelArt()
        let cleanup = DispatchGroup()
        queue.async(group: cleanup) { [self] in stopOwned() }
        artQueue.async(group: cleanup) {}  // 让正在读取的封面先清理临时目录。
        libraryQueue.async(group: cleanup) {}
        cleanup.notify(queue: .main, execute: done)
    }

    func stopAll() { runner.close(final: true) }

    func art(_ id: String, refresh: Bool = false, _ done: @escaping @MainActor @Sendable (CoverResult) -> Void) {
        guard !closing, Self.valid(id) else { return done(.failed) }
        covers.append((id, refresh, done))
        if covers.count > 6 { covers.removeFirst().2(.failed) }
        nextCover()
    }

    func cancelArt() {
        let old = covers; covers.removeAll()
        old.forEach { $0.2(.failed) }
    }

    func clearArt() {
        cancelArt()
        artQueue.async { [self] in cache.withLock { $0.clear() } }
    }

    private func nextCover() {
        guard !fetching, !covers.isEmpty, !closing else { return }
        fetching = true
        let (id, refresh, done) = covers.removeFirst()
        artQueue.async { [self] in
            dispatchPrecondition(condition: .onQueue(artQueue))
            let result = autoreleasepool {
                cache.withLock { cache in
                    cache.cover(id, refresh: refresh) { file in
                        guard running() else { return "failed" }
                        let r = script("art.applescript", [id, file.path], timeout: 3)
                        return r.ok ? r.out : "failed"
                    }
                }
            }
            DispatchQueue.main.async { [self] in
                fetching = false
                done(closing ? .failed : result); nextCover()
            }
        }
    }
}

enum CoverResult { case image(CGImage), absent, failed }

private struct ArtworkCache {
    let folder: URL
    private var noArt = [String: TimeInterval]()
    private var bytes: Int?
    private static let limit = 32 * 1024 * 1024

    init(folder: URL) { self.folder = folder }

    // 读缓存也走相同检查。原图只在临时目录，解码和缩图都在后台完成。
    private func thumbnail(_ url: URL) -> CGImage? {
        guard let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink == false, let size = info.fileSize,
              (1...12_000_000).contains(size),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              (1...16384).contains(w), (1...16384).contains(h), w * h <= 36_000_000 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 256
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }
        return image
    }

    // 缓存目录被替换成链接时，不沿链接读取、写入或清理。
    private var ownFolder: Bool {
        var info = stat()
        return lstat(folder.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR && info.st_uid == getuid()
    }

    // 只清理本应用按编号保存的普通文件。淘汰按最近读取时间，过期仍看写入时间。
    private mutating func trim(to limit: Int) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentAccessDateKey, .fileSizeKey]
        guard ownFolder, let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else { return }
        var entries = [(file: URL, size: Int, used: Date)](), total = 0
        for file in files where Music.valid(file.lastPathComponent) {
            guard let info = try? file.resourceValues(forKeys: keys), info.isRegularFile == true,
                  info.isSymbolicLink == false, let size = info.fileSize else { continue }
            entries.append((file, size, info.contentAccessDate ?? .distantPast))
            total += size
        }
        if total > limit || limit == 0 {
            for entry in entries.sorted(by: { $0.used < $1.used }) {
                if limit > 0 && total <= limit { break }
                if (try? fm.removeItem(at: entry.file)) != nil { total -= entry.size }
            }
        }
        bytes = total
    }

    mutating func clear() {
        noArt.removeAll()
        trim(to: 0)
    }

    mutating func cover(_ id: String, refresh: Bool, read: (URL) -> String) -> CoverResult {
        let file = folder.appendingPathComponent(id), fm = FileManager.default
        let now = ProcessInfo.processInfo.systemUptime
        if !refresh, let missed = noArt[id], now - missed < 60 { return .absent }
        if bytes == nil { trim(to: Self.limit) }
        let cached = ownFolder ? thumbnail(file) : nil
        if !refresh, let cached, let stamp = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           stamp.timeIntervalSinceNow > (id.hasPrefix("pl-") ? -3600 : -604800) { return .image(cached) }
        let fallback = cached.map(CoverResult.image) ?? .failed
        let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do { try fm.createDirectory(at: tmp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
        catch { return fallback }
        defer { try? fm.removeItem(at: tmp) }
        let raw = tmp.appendingPathComponent("art")
        let result = read(raw)
        if result == "none" {
            if noArt.count >= 128 { noArt.removeAll() }
            noArt[id] = now
            if ownFolder, let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
               info.isRegularFile == true && info.isSymbolicLink == false { try? fm.removeItem(at: file) }
            return .absent
        }
        guard result == "ok", let image = thumbnail(raw) else { return fallback }
        noArt[id] = nil
        store(image, file)
        return .image(image)
    }

    private mutating func store(_ image: CGImage, _ file: URL) {
        let data = NSMutableData(), fm = FileManager.default
        guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard ownFolder else { return }
            try data.write(to: file, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            let estimate = (bytes ?? 0) + data.length
            bytes = estimate
            if estimate > Self.limit { trim(to: Self.limit) }
        } catch { return }
    }
}
