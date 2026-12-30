// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit

@MainActor protocol MusicService: AnyObject {
    var isRunning: Bool { get }
    var playbackError: String? { get }
    func library(picks: Data, wakeIfNeeded: Bool, _ done: @escaping @MainActor @Sendable (String, Bool) -> Void)
    func librarySignature(_ done: @escaping @MainActor @Sendable (String?) -> Void)
    func cancelLibrary()
    func art(_ id: String, refresh: Bool, _ done: @escaping @MainActor @Sendable (CoverResult) -> Void)
    func cancelArt()
    func clearArt()
    func play(_ id: String, _ done: @escaping @MainActor @Sendable (String, Bool) -> Void)
    func command(_ line: String, _ done: @escaping @MainActor @Sendable (String?) -> Void)
    func playback(_ done: @escaping @MainActor @Sendable (Playback?) -> Void)
    func disown()
    func cancelPlay()
    func hush(_ done: @escaping @MainActor @Sendable () -> Void)
    func stopAll()
}
extension Music: MusicService {}

@MainActor protocol BeatSource: AnyObject {
    var onFailure: ((Bool) -> Void)? { get set }
    func setActive(_ value: Bool)
    func allowRetry()
    func shutdown()
}
extension MusicAudio: BeatSource {}

// 一个用途只留一个定时器。菜单跟踪和退出等待时仍可完成。
@MainActor class AppClock {
    enum Job { case notice, status, slow, timeout, cover, shelf, quit }
    var now: Double { ProcessInfo.processInfo.systemUptime }
    private final class Timers {
        var jobs = [Job: Timer]()
        deinit { for timer in jobs.values { timer.invalidate() } }
    }
    private let timers = Timers()
    func cancel(_ key: Job) { timers.jobs.removeValue(forKey: key)?.invalidate() }
    func after(_ delay: Double, _ key: Job, _ run: @escaping @MainActor @Sendable () -> Void) {
        cancel(key)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            // 定时器只装在主运行循环。
            MainActor.assumeIsolated {
                self?.cancel(key)
                run()
            }
        }
        timers.jobs[key] = timer
        RunLoop.main.add(timer, forMode: .common)
        if key == .quit { RunLoop.main.add(timer, forMode: .modalPanel) }
    }
}

struct Appearance {
    let people: [(id: String, name: String)]
    let theme: String
    private let defaults: UserDefaults
    var festival: Bool {
        didSet { defaults.set(festival, forKey: "festival") }
    }

    init(defaults: UserDefaults = .standard,
         characters: [String] = Bundle.main.object(forInfoDictionaryKey: "PushPlayCharacters") as? [String] ?? []) {
        self.defaults = defaults
        let ids = characters.isEmpty ? ["raccoon"] : characters
        people = ids.map { ($0, L("person_" + $0)) }
        let saved = defaults.string(forKey: "theme") ?? ""
        theme = ids.contains(saved) ? saved : ids[0]
        festival = saved == "goat" || defaults.bool(forKey: "festival")
        if saved == "goat" { defaults.set(true, forKey: "festival") }
        if saved != theme { defaults.set(theme, forKey: "theme") }
    }
}

// 进程退出自动释锁。即使锁文件还在也能重新打开。
final class InstanceLock {
    private var fd: Int32 = -1
    func acquire(in directory: URL) -> Bool {
        guard fd == -1 else { return false }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        fd = open(directory.appendingPathComponent("instance.lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        return fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0
    }
    deinit { if fd >= 0 { close(fd) } }
}

final class EventLog: Sendable {
    static let limit = 256 * 1024
    private let file: FileHandle?
    private let lock = NSLock()
    private let format = DateFormatter()
    init(_ url: URL) {
        format.dateFormat = "HH:mm:ss.SSS"
        let fd = open(url.path, O_WRONLY | O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        var info = stat()
        guard fd >= 0, fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_nlink == 1, info.st_uid == getuid(), fchmod(fd, 0o600) == 0, ftruncate(fd, 0) == 0 else {
            if fd >= 0 { close(fd) }
            file = nil
            return
        }
        file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }
    func append(_ event: String) {
        lock.withLock {
            guard let file else { return }
            let line = Data("\(format.string(from: Date())) \(event.prefix(160))\n".utf8)
            do {
                if try file.offset() + UInt64(line.count) > Self.limit {
                    try file.truncate(atOffset: 0)
                    try file.seek(toOffset: 0)
                }
                try file.write(contentsOf: line)
            } catch { return }
        }
    }
}

#if T3_STUB
func log(_ s: String) {}
#else
private let events = EventLog(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/PushPlay.log"))
func log(_ s: String) { events.append(s) }
#endif

// 临时消息按先后显示，读库和慢载提示一直保留到解决或点击。
@MainActor final class AppNotices {
    enum Group { case menu, keys, library, playback, slow, sound, network }
    private var notes: [(group: Group, value: Notice)] = []
    private let stage: StageControl, clock: AppClock
    var visible = false { didSet { if visible != oldValue { render() } } }
    var current: Notice? { notes.first?.value }
    init(_ stage: StageControl, _ clock: AppClock) { self.stage = stage; self.clock = clock }

    private func permanent(_ group: Group) -> Bool { group == .library || group == .slow }

    func clear(_ group: Group) {
        let redraw = notes.first?.group == group
        notes.removeAll { $0.group == group }
        if redraw { render() }
    }

    func show(_ key: String, _ action: String?, _ group: Group, detail: String = "") {
        let labels = ["login":"settings", "automation":"settings", "audio":"settings",
                      "music":"open", "network":"check", "retry":"again", "retryAudio":"again"]
        let note = Notice(text: L(key).replacingOccurrences(of: "#", with: detail),
                          button: action.map { L(labels[$0] ?? $0).replacingOccurrences(of: " ", with: "\u{a0}") }, action: action)
        if let old = notes.first(where: { $0.group == group }), old.value.text == note.text,
           old.value.action == action { return }
        let wasFirst = notes.first?.group == group
        notes.removeAll { $0.group == group }
        let index = permanent(group) ? notes.count : (notes.firstIndex { permanent($0.group) } ?? notes.count)
        notes.insert((group, note), at: index)
        if wasFirst || index == 0 { render() }
    }

    func follow(_ action: String?) -> String {
        let next = action ?? current?.action ?? "retry"
        if let first = notes.first, first.value.action == next { clear(first.group) }
        return next
    }

    func render() {
        clock.cancel(.notice)
        guard visible else { return }
        stage.notice(current)
        if let group = notes.first?.group, !permanent(group) {
            clock.after(8, .notice) { [weak self] in self?.clear(group) }
        }
    }
}
