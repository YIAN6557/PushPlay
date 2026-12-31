// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit

// 替身只记录最后一次结果。测试不打开窗口、不启动音乐。
final class StubStage: StageControl {
    var mode = StageMode.hidden, onEvent: (@MainActor (StageEvent) -> Void)?
    var tapes = [TapeItem](), covers = Set<String>()
    var message: Notice?, state: NowPlaying?, pulse = Pulse()
    var moves = 0, ends = 0, loads = 0, installs = 0, festival = false, lowPower = false
    var holdQuit = false, quitReply: (() -> Void)?
    func summon() {
        moves += 1
        if mode == .hidden { mode = .entering; onEvent?(.shown) }
        else if mode == .select { dismiss(); return }
        mode = .select
        onEvent?(.selecting(true))
        request()
    }
    func dismiss() { mode = .hidden; covers.removeAll(); onEvent?(.selecting(false)); onEvent?(.hidden) }
    func quit(_ done: @escaping () -> Void) {
        if holdQuit { quitReply = done } else { dismiss(); done() }
    }
    private func request(recheck: Bool = false) {
        guard mode == .select else { return }
        let page = tapes.prefix(6).map(\.id)
        onEvent?(.covers(CoverPage(visible:page,missing:page.filter { !covers.contains($0) },recheck:recheck)))
    }
    func setLibrary(_ items: [TapeItem], recheck: Bool) {
        installs += 1
        tapes = items
        covers.formIntersection(tapes.prefix(6).map(\.id))
        request(recheck:recheck)
    }
    func setCover(_ image: CGImage?, for id: String) {
        if image != nil { covers.insert(id) } else { covers.remove(id) }
    }
    func musicClosed(_ pid: pid_t) {}
    func loading() { loads += 1; state = nil; if mode != .hidden { mode = .parking; onEvent?(.selecting(false)) } }
    func nowPlaying(_ state: NowPlaying) { self.state = state; if mode == .parking { mode = .corner } }
    func ended() { ends += 1; state = nil; if mode != .hidden { mode = .select; onEvent?(.selecting(true)) } }
    func notice(_ notice: Notice?) { message = notice }
    func receive(_ pulse: Pulse) { self.pulse = pulse }
    func setFestival(_ on: Bool, switched: Bool) { festival = on }
    func setLowPower(_ on: Bool) { lowPower = on }
}

final class StubDefaults: UserDefaults {
    private var values = [String: Any]()
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func string(forKey key: String) -> String? { values[key] as? String }
}

final class StubAudio: BeatSource {
    var onFailure: ((Bool) -> Void)?
    var active = false, retries = 0
    func setActive(_ value: Bool) { active = value }
    func allowRetry() { retries += 1 }
    func shutdown() { active = false }
}

final class StubMusic: MusicService {
    static let sample = #"{"items":[{"id":"pl-A","kind":"playlist","name":"夜车","count":1},{"id":"al-A","kind":"album","artist":"✨","name":"夜车"}],"tracks":3}"#
    var isRunning = true, playbackError: String?, reads = 0, stopped = 0, cancelled = 0, disowned = 0
    var info: Playback? = Playback(state: .playing, title: "🎧", artist: "Test", position: 1, owned: true)
    var libraryReply = (sample, true), playReply = ("playlist", true)
    var commands = [String](), artIDs = [String](), refreshedIDs = [String](), artClears = 0
    var holdPlay = false, holdStatus = false, holdQuit = false, commandError: String?
    var playAnswers = [@MainActor @Sendable (String, Bool) -> Void](), statusAnswers = [@MainActor @Sendable (Playback?) -> Void]()
    var quitReply: (@MainActor @Sendable () -> Void)?, getArt: ((String, @escaping (CGImage?) -> Void) -> Void)?
    var probes = 0, wakes = 0, cancelledReads = 0
    var holdRead = false, holdProbe = false, stamp: String? = "original"
    var lastPicks = Data()
    var readAnswers = [@MainActor @Sendable (String, Bool) -> Void](), probeAnswers = [@MainActor @Sendable (String?) -> Void]()
    func library(picks: Data, wakeIfNeeded: Bool, _ done: @escaping @MainActor @Sendable (String, Bool) -> Void) {
        if !isRunning && !wakeIfNeeded { done("launch", false); return }
        if !isRunning { wakes += 1 }
        reads += 1
        lastPicks = picks
        if holdRead { readAnswers.append(done) } else { done(libraryReply.0, libraryReply.1) }
    }
    func librarySignature(_ done: @escaping @MainActor @Sendable (String?) -> Void) {
        probes += 1
        if holdProbe { probeAnswers.append(done) } else { done(stamp) }
    }
    func cancelLibrary() { cancelledReads += 1 }
    func art(_ id: String, refresh: Bool, _ done: @escaping @MainActor @Sendable (CoverResult) -> Void) {
        artIDs.append(id)
        if refresh { refreshedIDs.append(id) }
        if let getArt { getArt(id) { done($0.map(CoverResult.image) ?? .absent) } }
        else { done(.absent) }
    }
    func cancelArt() {}
    func clearArt() { artClears += 1 }
    func play(_ id: String, _ done: @escaping @MainActor @Sendable (String, Bool) -> Void) {
        if holdPlay { playAnswers.append(done) } else { done(playReply.0, playReply.1) }
    }
    func command(_ line: String, _ done: @escaping @MainActor @Sendable (String?) -> Void) { commands.append(line); done(commandError) }
    func playback(_ done: @escaping @MainActor @Sendable (Playback?) -> Void) {
        if holdStatus { statusAnswers.append(done) } else { done(info) }
    }
    func disown() { disowned += 1 }
    func cancelPlay() { cancelled += 1 }
    func hush(_ done: @escaping @MainActor @Sendable () -> Void) {
        stopped += 1
        if holdQuit { quitReply = done } else { done() }
    }
    func stopAll() {}
}

@MainActor final class StubClock: AppClock {
    private var time = 0.0
    override var now: Double { time }
    private var pending = [Job: (at: Double, run: @MainActor @Sendable () -> Void)]()
    var count: Int { pending.count }
    override func cancel(_ key: Job) { pending.removeValue(forKey: key) }
    override func after(_ delay: Double, _ key: Job, _ run: @escaping @MainActor @Sendable () -> Void) { pending[key] = (time + delay, run) }
    func advance(_ delta: Double) {
        let end = time + delta
        while let (key, job) = pending.min(by: { $0.value.at < $1.value.at }), job.at <= end {
            cancel(key); time = job.at; job.run()
        }
        time = end
    }
}

@MainActor final class Fixture {
    let stage = StubStage(), audio = StubAudio(), music = StubMusic(), clock = StubClock()
    let defaults = StubDefaults(), app: App
    init(store: URL? = nil, characters: [String] = ["raccoon"]) {
        app = App(stage: stage, music: music, audio: audio, appearance: Appearance(defaults: defaults, characters: characters),
                  store: store, clock: clock)
    }
    func waitRead() throws {
        let until = Date().addingTimeInterval(4)
        while app.library.reading {
            guard Date() < until else { throw Failure("模拟读库超时") }
            RunLoop.main.run(until: Date().addingTimeInterval(0.002))
        }
    }
}

@MainActor func smokeTest() throws {
    let f = Fixture()
    f.app.start(atLogin: false)
    try f.waitRead()
    precondition(f.stage.tapes.count == 2)
    f.stage.onEvent?(.play(f.stage.tapes[0]))
    f.clock.advance(1)
    precondition(f.stage.state?.playing == true && f.audio.active)
    #if DEBUG
    f.app.debugActions(CommandLine.arguments)
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    #endif
    f.app.dismiss()
    var exits = 0
    f.app.beginQuit { exits += 1 }
    precondition(!f.audio.active && exits == 1)
    print("替身选带、播放、收起和退出通过，新春开关 \(f.stage.festival ? 1 : 0)")
}
