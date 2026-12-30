// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit
import ServiceManagement
import Carbon.HIToolbox

private final class LoginDouble: LoginService {
    var status = SMAppService.Status.notRegistered
    var fail = false, approval = false
    func register() throws {
        if fail { throw Failure("模拟登录项失败") }
        status = approval ? .requiresApproval : .enabled
    }
    func unregister() throws { status = .notRegistered }
}

@MainActor private func systemChecks(_ directory: URL) throws {
    let a = InstanceLock(), b = InstanceLock()
    precondition(a.acquire(in: directory) && !b.acquire(in: directory))
    let url = directory.appendingPathComponent("log")
    let logger = EventLog(url)
    DispatchQueue.concurrentPerform(iterations: 6000) { logger.append("第 \($0) 次状态变化，检查并发写入和自动清理。") }
    let bytes = try Data(contentsOf: url)
    precondition(!bytes.isEmpty && bytes.count <= EventLog.limit && String(data: bytes, encoding: .utf8) != nil)
    let d = StubDefaults()
    for old in ["legacy1", "legacy2", "unknown", "goat"] {
        d.set(old, forKey: "theme")
        let a = Appearance(defaults: d)
        precondition(a.people.count == 1 && a.theme == "raccoon" && d.string(forKey: "theme") == "raccoon")
        precondition(a.festival == (old == "goat"))
    }
    let event = NSAppleEventDescriptor(eventClass: kCoreEventClass, eventID: kAEOpenApplication,
                                       targetDescriptor: nil, returnID: -1, transactionID: 0)
    precondition(!App.launchedAtLogin(nil) && !App.launchedAtLogin(event))
    event.setParam(NSAppleEventDescriptor(enumCode: keyAELaunchedAsLogInItem), forKeyword: keyAEPropData)
    precondition(App.launchedAtLogin(event))
    let f = Fixture()
    f.app.start(atLogin: true)
    precondition(!f.app.shown && f.music.reads == 0 && !f.audio.active)
    f.app.unavailableKeys = ["p", "q"]
    f.app.summon()
    try f.waitRead()
    precondition(f.stage.message?.text.contains("⌃⌥P / ⌃⌥Q") == true && f.stage.message?.action == "ok")
    f.stage.onEvent?(.fix("ok"))
    precondition(f.stage.message == nil)
    f.app.toggleFestival()
    precondition(f.stage.festival && Appearance(defaults: f.defaults).festival)
    f.stage.onEvent?(.ready)
    precondition(f.stage.festival && f.stage.tapes.count == 2)
    f.app.dismiss(); f.app.summon()
    try f.waitRead()
    precondition(f.stage.message == nil && f.music.reads == 2)
    let service = LoginDouble()
    var settings = 0
    func toggle() { f.app.updateLogin(service) { settings += 1 } }
    toggle(); precondition(service.status == .enabled)
    toggle(); precondition(service.status == .notRegistered)
    service.approval = true
    toggle(); toggle()
    precondition(service.status == .requiresApproval && settings == 2)
    service.status = .notRegistered; service.fail = true
    toggle(); precondition(f.stage.message?.action == "login")
    f.stage.onEvent?(.failed("模拟失败"))
    precondition(!f.app.shown && !f.audio.active)

    for mode in [StageMode.hidden, .entering, .select, .inserting, .parking, .corner, .leaving] {
        let g = Fixture()
        g.stage.mode = mode
        g.stage.holdQuit = true; g.music.holdQuit = true
        var done = 0
        g.app.beginQuit { done += 1 }
        g.app.beginQuit { done += 10 }
        g.app.summon(); g.app.next()
        precondition(done == 0 && g.music.commands.isEmpty && g.music.stopped == 1 && g.stage.moves == 0)
        g.stage.quitReply?()
        precondition(done == 0)
        if mode != .leaving { g.music.quitReply?() }
        g.clock.advance(3)
        g.music.quitReply?()
        precondition(done == 1 && g.clock.count == 0)
    }
    let control = Fixture()
    control.music.commandError = "denied"
    control.app.playPause()
    try control.waitRead()
    precondition(control.app.shown && control.stage.message?.action == "automation")
    let timer = AppClock()
    var fired = 0
    timer.after(0.005, .status) { fired += 100 }
    timer.after(0, .status) { fired += 1 }
    timer.after(0, .cover) { fired += 10 }
    timer.cancel(.cover)
    RunLoop.main.run(until: Date().addingTimeInterval(0.025))
    precondition(fired == 1)
    print("单实例、并发日志、迁移、登录项、冲突提示、新春记忆和七阶段退出通过")
}

@MainActor private func localizationChecks(_ expected: String) {
    for tag in ["zh-TW", "zh-Hans", "zh_Hant", "zh"] { precondition(interfaceLanguage(tag) == "zh") }
    for tag in ["ja", "en-US", "fr", ""] { precondition(interfaceLanguage(tag) == "en") }
    precondition(language == expected && Set(playlistMarks).count == 2)
    for (key, pair) in phrases {
        precondition(!pair.zh.isEmpty && !pair.en.isEmpty && pair.zh != pair.en)
        precondition(L(key) == (expected == "zh" ? pair.zh : pair.en))
    }
    let f = Fixture()
    f.stage.mode = .select
    f.app.toggleFestival()
    for status in [true, false] {
        let menu = f.app.makeMenu(status: status, login: .requiresApproval)
        precondition(menu.item(withTitle: L("characters")) == nil)
        precondition(menu.item(withTitle: L("festival"))?.state == .on)
        precondition(menu.item(withTitle: L("quit"))?.keyEquivalent == "q")
        precondition(menu.item(withTitle: L("quit"))?.keyEquivalentModifierMask == [.control, .option])
        precondition((menu.item(withTitle: L("login"))?.state == .mixed) == status)
        precondition((menu.item(withTitle: L("clearArt"))?.action == #selector(App.clearArt)) == status)
        precondition((menu.item(withTitle: L("summon"))?.keyEquivalent == "p") == status)
        for key in ["previous", "playPause", "next", "dismiss", "about", "quit"] {
            guard let entry = menu.item(withTitle: L(key)), let selector = entry.action else { fatalError(key) }
            precondition(f.app.responds(to: selector) && entry.target === f.app)
        }
    }
    f.app.clearArt(); precondition(f.music.artClears == 1)
    f.app.unavailableKeys = ["p"]
    let conflict = f.app.makeMenu(status: true, login: .enabled)
    precondition(conflict.item(withTitle: L("summon"))?.keyEquivalent == "")
    precondition(conflict.item(withTitle: L("login"))?.state == .on)
    let more = Fixture(characters: ["raccoon", "sample"])
    precondition(more.app.makeMenu(status: true, login: .notRegistered).item(withTitle: L("characters")) != nil)
    print("\(expected) 的 \(phrases.count) 对词条、两类菜单、快捷键和角色分组通过")
}

@MainActor private func libraryChecks(_ directory: URL) throws {
    try checkShelfLimit(directory.appendingPathComponent("boundary.json"))
    let store = directory.appendingPathComponent("shelf.json")
    try Data("{".utf8).write(to: store)
    let f = Fixture(store: store)
    f.music.isRunning = false
    f.music.libraryReply = ("missing", false)
    f.app.summon()
    precondition(f.stage.message?.text == L("openToRead"))
    try f.waitRead()
    precondition(f.music.wakes == 0 && f.music.reads == 0)
    f.app.refresh()
    precondition(f.stage.message?.text == L("starting"))
    try f.waitRead()
    precondition(f.stage.message?.text == L("missing") && f.stage.message?.action == "retry" && f.stage.tapes.isEmpty)
    f.music.isRunning = true
    let errors = [("launch","launch","retry"), ("denied","denied","automation"), ("timeout","readTimeout","retry"),
                  ("failed","readFailed","retry"), ("bad","readFailed","retry")]
    for (error, text, action) in errors {
        f.music.libraryReply = (error, error == "bad")
        f.app.refresh(); try f.waitRead()
        precondition(f.stage.message?.text == L(text) && f.stage.message?.action == action)
    }
    for count in [0, 3] {
        f.music.libraryReply = ("{\"tracks\":\(count),\"items\":[]}", true)
        f.app.refresh(); try f.waitRead()
        precondition(f.stage.tapes.isEmpty && f.stage.message?.text == L(count == 0 ? "empty" : "noTapes"))
        precondition(f.stage.message?.action == "music")
    }
    f.music.libraryReply = (StubMusic.sample, true)
    f.app.refresh(); try f.waitRead()
    precondition(f.stage.tapes.count == 2 && f.stage.message == nil)
    precondition(f.stage.tapes.first?.artist == L("oneSong") && f.stage.tapes.last?.artist == "✨")
    let cached = Fixture(store: store)
    cached.music.libraryReply = ("denied", false)
    cached.app.summon(); try cached.waitRead()
    cached.clock.advance(10)
    precondition(cached.stage.tapes.count == 2 && cached.stage.message == nil && cached.music.artIDs.isEmpty)
    cached.music.libraryReply = (StubMusic.sample, true)
    cached.app.refresh(); try cached.waitRead()
    precondition(cached.stage.message == nil)
    let raw = """
        {"items":[{"id":"al-1","kind":"album","name":"💿","sub":"旧艺人"},{"id":"al-1","kind":"album"},
        {"id":"pl-..","kind":"playlist"},{"id":"pl-AB","kind":"album"},
        {"id":"pl-1","kind":"playlist","count":0},{"id":"pl-2","kind":"playlist","name":" ","sub":"12 首"}]}
        """
    let legacy = Shelf.decode(Data(raw.utf8))!
    let valid = legacy.tapes
    precondition(valid.count == 2 && valid[0].artist == "旧艺人" && valid[1].name == L("unknown"))
    precondition(valid[1].artist == L("songs").replacingOccurrences(of: "#", with: "12"))
    let canonical = try JSONEncoder().encode(legacy)
    precondition(!String(decoding: canonical, as: UTF8.self).contains(#""sub":"#))
    precondition(Shelf.decode(canonical)?.tapes.map(\.artist) == valid.map(\.artist))

    let long = String(repeating: "🎶声音", count: 120)
    let records = (0..<12001).map { i in
        "{\"id\":\"pl-\(i)\",\"kind\":\"playlist\",\"name\":\"\(i < 2 ? long : "播放列表")\",\"count\":2}"
    }
    f.music.libraryReply = ("{\"items\":[" + records.joined(separator: ",") + "]}", true)
    f.app.refresh(); try f.waitRead()
    precondition(f.stage.tapes.count == 12001 && f.stage.tapes[0].name == long && f.stage.tapes[1].name == long)
    var answers = [(CGImage?) -> Void]()
    f.music.getArt = { _, reply in answers.append(reply) }
    f.clock.advance(0.1)
    precondition(f.music.artIDs == ["pl-0"])
    for page in 1...2000 {
        let ids = (0..<6).map { "pl-\(page * 6 + $0)" }
        f.stage.onEvent?(.covers(CoverPage(ids)))
    }
    f.clock.advance(0.1)
    let image = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
    precondition(f.music.artIDs == ["pl-0", "pl-12000"] && answers.count == 2)
    answers[0](image)
    precondition(f.stage.covers.isEmpty)
    answers[1](image)
    precondition(f.stage.covers == ["pl-12000"])
    f.stage.onEvent?(.covers(CoverPage(["pl-2","pl-2","pl-..","al-F","pl-1"])))
    f.clock.advance(0.1)
    answers[2](nil)
    precondition(f.music.artIDs.suffix(2) == ["pl-2", "pl-1"])
    f.app.dismiss()
    answers[3](image)
    precondition(f.stage.covers.isEmpty)
    f.music.getArt = nil
    f.app.summon()
    f.stage.onEvent?(.covers(CoverPage(["pl-1","pl-2","pl-3","pl-4","pl-5","pl-6","pl-0","pl-10"])))
    f.clock.advance(1)
    precondition(f.music.artIDs.suffix(7) == ["pl-1", "pl-2", "pl-3", "pl-4", "pl-5", "pl-6", "pl-0"])
    print("未安装、启动、空库、拒权、坏缓存、旧缓存恢复、12001 盘、2000 次换页和过期封面通过")
}

@MainActor private func checkShelfLimit(_ file: URL) throws {
    let limit = MusicScripts.limit
    var bytes = Data(StubMusic.sample.utf8)
    bytes.append(Data(repeating: 32, count: limit - bytes.count))
    try bytes.write(to: file)
    let f = Fixture(store: file)
    f.music.libraryReply = ("tooLarge", false)
    f.app.summon(); try f.waitRead()
    let prior = f.stage.tapes.map(\.id)
    guard prior == ["pl-A", "al-A"], f.stage.message == nil else { throw Failure("达到上限时应能恢复旧架") }
    f.app.refresh(); try f.waitRead()
    precondition(f.stage.message?.text == L("tooLarge") && f.stage.message?.action == "ok")
    f.stage.onEvent?(.fix("ok"))
    precondition(f.stage.message == nil && f.music.reads == 2)

    // 超过一字节，即使 JSON 合法，仍须保留上次完整的画面和缓存。
    bytes.append(32)
    let installs = f.stage.installs
    f.music.libraryReply = (String(decoding: bytes, as: UTF8.self), true)
    f.app.refresh(); try f.waitRead()
    let intact = try Data(contentsOf: file)
    precondition(f.stage.installs == installs && f.stage.tapes.map(\.id) == prior && f.stage.message?.text == L("tooLarge"))
    precondition(intact.count == limit && intact.elementsEqual(bytes.dropLast()))
    try bytes.write(to: file)
    let oversized = Fixture(store: file)
    oversized.music.libraryReply = ("tooLarge", false)
    oversized.app.summon(); try oversized.waitRead()
    precondition(oversized.stage.tapes.isEmpty && oversized.stage.message?.text == L("tooLarge"))
    print("缓存上限 \(limit) 字节可恢复，超 1 字节不覆盖旧架，手动刷新显示专用提示")
}

@MainActor func runChecks() throws {
    let args = CommandLine.arguments
    guard args.count >= 3 else { throw Failure("请运行 scripts/check.sh") }
    let directory = URL(fileURLWithPath: args[2])
    switch args[1] {
    case "system": try systemChecks(directory)
    case "library": try libraryChecks(directory)
    case "ranking": try checkRanking(directory)
    case "updates": try updateChecks(directory)
    case "zh", "zh-Hant", "en": localizationChecks(args[1] == "en" ? "en" : "zh"); try inspectNotices()
    case "music": try checkMusic(directory)
    case "album": try checkAlbums(directory)
    case "audio": try checkAudio()
    case "handoff": try checkHandoff(directory)
    case "playback": try playbackChecks()
    case "stress": try stressChecks()
    default: throw Failure("未知检查组")
    }
}

@MainActor private func playbackChecks() throws {
    let f = Fixture(), stage = f.stage, player = f.app.playback, music = f.music, clock = f.clock
    f.app.summon()
    try f.waitRead()
    let a = stage.tapes[0], b = stage.tapes[1]
    func event(_ value: StageEvent) { stage.onEvent?(value) }
    func update(_ state: Playback.State, _ position: Double = 1, _ owned: Bool? = true) {
        music.info = Playback(state: state, title: "歌 🎵", artist: "词", position: position, owned: owned)
        player.changed(state)
        clock.advance(state == .stopped ? 1.3 : 0.2)
    }
    music.holdPlay = true
    event(.play(a)); event(.play(b))
    precondition(music.playAnswers.count == 2)
    music.playAnswers[1]("album", true)
    music.playAnswers[0]("failed", false)
    music.info?.position = 0
    clock.advance(7.9)
    precondition(stage.state == nil && stage.message == nil && stage.loads == 2 && !f.audio.active)
    clock.advance(0.2)
    precondition(stage.message?.action == "choose")
    event(.fix("choose"))
    precondition(stage.mode == .select)
    update(.playing)
    precondition(stage.state?.playing == true && stage.state?.title == "歌 🎵" && stage.message == nil && f.audio.active)
    event(.previous); event(.next)
    clock.advance(0.25); event(.next)
    clock.advance(0.25); event(.playPause)
    precondition(music.commands == ["previous track", "next track", "playpause"])
    update(.paused, 0)
    clock.advance(48)
    precondition(!f.audio.active && stage.state?.playing == false && music.cancelled == 0)
    update(.playing)
    f.audio.onFailure?(true); precondition(stage.message?.action == "audio")
    clock.advance(10); f.audio.onFailure?(true); precondition(stage.message == nil)
    player.retryAudio()
    f.audio.onFailure?(false); precondition(stage.message?.action == "retryAudio")
    event(.fix("retryAudio"))
    precondition(f.audio.retries == 2)
    func power(_ name: Notification.Name) { f.app.powerChanged(Notification(name: name)) }
    power(NSWorkspace.willSleepNotification); power(.init("com.apple.screenIsLocked"))
    power(NSWorkspace.screensDidSleepNotification); power(NSWorkspace.sessionDidResignActiveNotification)
    power(NSWorkspace.didWakeNotification); power(.init("com.apple.screenIsUnlocked"))
    power(NSWorkspace.screensDidWakeNotification); clock.advance(1)
    precondition(!f.audio.active && !stage.pulse.live)
    power(NSWorkspace.sessionDidBecomeActiveNotification); clock.advance(0.01)
    precondition(f.audio.active)
    f.app.dismiss()
    precondition(!f.audio.active)
    update(.stopped)
    precondition(!player.hasTape && stage.ends == 1 && stage.mode == .hidden)
    f.app.summon()
    precondition(stage.message?.text == L("finished"))
    event(.fix("choose"))
    music.holdPlay = false
    music.info = Playback(state: .playing, position: 12, owned: true)
    event(.play(b)); clock.advance(0.4)
    update(.playing, 1, false)
    precondition(!player.hasTape && !f.audio.active && music.disowned == 2 && stage.message?.text == L("external"))
    event(.play(a)); update(.playing)
    music.holdStatus = true
    player.changed(.paused); clock.advance(0.2)
    precondition(music.statusAnswers.count == 1)
    music.holdStatus = false
    event(.play(b)); clock.advance(0.25)
    music.statusAnswers[0](Playback(state: .stopped))
    precondition(stage.state?.playing == true && stage.ends == 2)
    update(.playing, 0, nil)
    clock.advance(4)
    power(.init("com.apple.screenIsLocked")); clock.advance(100)
    power(.init("com.apple.screenIsUnlocked")); clock.advance(40)
    precondition(music.cancelled == 0)
    clock.advance(1)
    precondition(music.cancelled == 1 && stage.message?.text == L("timeout") && !player.hasTape)
    music.holdPlay = true
    event(.play(a)); clock.advance(46)
    music.playAnswers.last?("playlist", true)
    precondition(music.cancelled == 2 && !player.hasTape && stage.message?.text == L("timeout"))
    music.holdPlay = false
    for (reason, action) in [("denied","automation"),("removed","reload"),("ambiguous","ok"),("edited","ok"),("missing","retry"),("failed","music")] {
        music.playReply = (reason, false)
        event(.play(a))
        precondition(stage.message?.action == action && !player.hasTape)
    }
    f.app.networkChanged(true)
    music.playReply = ("playlist", true)
    event(.play(a)); update(.playing)
    precondition(stage.state?.playing == true && f.audio.active)
    f.app.networkChanged(false)
    music.info = nil; music.playbackError = "denied"
    player.changed(.playing); clock.advance(0.2)
    precondition(stage.message?.action == "automation" && !player.hasTape)
    music.holdPlay = true
    event(.play(b)); player.closedMusic()
    precondition(stage.message?.text == L("launch"))
    event(.play(b))
    var ended = 0
    f.app.beginQuit { ended += 1 }
    music.playAnswers.last?("playlist", true)
    clock.advance(100)
    precondition(ended == 1 && clock.count == 0 && !f.audio.active && music.stopped == 1)
    print("快速换盘、迟到回包、慢载、硬超时、暂停、断网本地歌、控制、撤权、手动换歌、锁屏和隐藏播完通过")
}

@MainActor private func footprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var size = mach_msg_type_number_t(MemoryLayout.size(ofValue:info)/MemoryLayout<integer_t>.stride)
    let status = withUnsafeMutablePointer(to:&info) { pointer in
        pointer.withMemoryRebound(to:integer_t.self, capacity:Int(size)) {
            task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&size)
        }
    }
    return status == KERN_SUCCESS ? info.phys_footprint : 0
}

@MainActor private func stressChecks() throws {
    let f = Fixture()
    f.app.summon(); try f.waitRead()
    let tape = f.stage.tapes[0]
    f.app.dismiss()
    var samples = [UInt64]()
    let before = f.clock.now
    for i in 1...1080 {
        autoreleasepool {
            f.app.summon()
            for j in 0..<6 { f.stage.onEvent?(.covers(CoverPage([j % 2 == 0 ? "al-A" : "pl-A"]))) }
            f.clock.advance(1)
            f.stage.onEvent?(.play(tape))
            f.clock.advance(3)
            precondition(f.audio.active && f.stage.state?.playing == true)
            f.music.info = Playback(state: .paused, position: 1, owned: true); f.app.playback.changed(.paused); f.clock.advance(1)
            f.music.info = Playback(state: .playing, position: 1, owned: true); f.app.playback.changed(.playing); f.clock.advance(2)
            f.app.dismiss()
            f.music.info = Playback(state: .stopped, position: 1, owned: true); f.app.playback.changed(.stopped); f.clock.advance(3)
            f.music.info = Playback(state: .playing, position: 1, owned: true)
            f.music.artIDs.removeAll(keepingCapacity: true)
            precondition(!f.audio.active && f.clock.count == 0 && !f.app.playback.hasTape)
        }
        if i % 180 == 0 { samples.append(footprint()) }
    }
    precondition(f.clock.now - before == 10800 && f.stage.ends == 1080)
    precondition(samples.min()! > 0 && samples.max()! < 60_000_000 && samples.last! <= samples.first! + 2_000_000)
    print("模拟 10800 秒，1080 轮收放与选播，6480 次换页，收起无工作定时器。每 30 分钟的本进程占用（字节）", samples)
}

// 按舞台字号检查窄窗口的换行。出图仅用于校对文案，无需真实窗口。
@MainActor private func inspectNotices() throws {
    let tests = [
        ("ambiguous","ok"), ("edited","ok"), ("tooLarge","ok"),
        ("starting",nil), ("openToRead","music"), ("missing","retry"), ("launch","retry"), ("empty","music"), ("noTapes","music"),
        ("denied","automation"), ("listenDenied","audio"), ("audioLost","retryAudio"), ("offline","network"),
        ("readFailed","retry"), ("readTimeout","retry"), ("slow","choose"), ("timeout","choose"),
        ("removed","reload"), ("failed","music"), ("controlFailed","music"), ("finished","choose"),
        ("external","choose"), ("shortcuts","ok"), ("loginFailed","login"), ("settingsFailed","audio")
    ]
    let width = 600, height = 62 * ((tests.count+1)/2) + 16
    let space = CGColorSpaceCreateDeviceRGB()
    guard let c = CGContext(data: nil, width: width*2, height: height*2, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw Failure("检查画布未创建")
    }
    c.scaleBy(x: 2, y: 2)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    NSColor(white: 0.92, alpha: 1).setFill()
    c.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let limits = NSSize(width: 246, height: 200)
    for (i, test) in tests.enumerated() {
        let f = Fixture()
        f.app.notes.show(test.0, test.1, .menu, detail: "⌃⌥P / ⌃⌥Q")
        let note = f.app.notes.current!
        precondition(note.action == test.1 && note.text != test.0)
        let text = NSMutableAttributedString(string: note.text, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white, .paragraphStyle: style
        ])
        if let button = note.button {
            text.append(NSAttributedString(string: "    " + button, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .bold), .paragraphStyle: style,
                .foregroundColor: NSColor(calibratedRed: 1, green: 0.68, blue: 0.38, alpha: 1)
            ]))
        }
        let bounds = text.boundingRect(with: limits, options: [.usesLineFragmentOrigin, .usesFontLeading])
        precondition(bounds.width <= limits.width + 1 && ceil(bounds.height) <= 22)
        let box = NSRect(x: 15 + (i%2)*300, y: height - 62*(i/2+1), width: 270, height: 52)
        NSColor(white: 0.09, alpha: 0.95).setFill()
        NSBezierPath(roundedRect: box, xRadius: 12, yRadius: 12).fill()
        text.draw(in: NSRect(x: box.minX+12, y: box.midY-ceil(bounds.height/2), width: 246, height: ceil(bounds.height)+1))
    }
    if let dest = ProcessInfo.processInfo.environment["PUSHPLAY_CHECK_IMAGES"], let image = c.makeImage() {
        let url = URL(fileURLWithPath: dest).appendingPathComponent(language + ".png")
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        guard let data else { throw Failure("无法输出文字检查图") }
        try data.write(to: url)
    }
    print("\(tests.count) 组提示及按钮在 246 点宽度内通过排版检查")
}

// 手动推进时钟，所有回复均来自替身。
@MainActor private func updateChecks(_ dir: URL) throws {
    let f = Fixture(store: dir.appendingPathComponent("library.json"))
    let app = f.app, clock = f.clock, music = f.music, stage = f.stage
    func shelf(_ ids: [String], _ stamp: String) -> String {
        let rows = ids.map { id -> String in
            let kind = id.hasPrefix("al-") ? "album" : "playlist"
            return #"{"id":"\#(id)","kind":"\#(kind)","name":"曲集\#(id)"}"#
        }
        return #"{"signature":"\#(stamp)","items":[\#(rows.joined(separator: ","))]}"#
    }
    func ids() -> [String] { stage.tapes.map(\.id) }
    let original = ["pl-1","pl-2","pl-3","al-4","al-5","al-6","pl-7","al-8"]
    let image = CGContext(data:nil,width:4,height:4,bitsPerComponent:8,bytesPerRow:16,
                          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()
    music.getArt = { _, done in done(image) }
    music.libraryReply = (shelf(original, "original"), true)
    app.summon()
    try f.waitRead()
    clock.advance(2.99)
    precondition(ids() == original && music.reads == 1 && music.probes == 0 && music.artIDs.count == 6)
    clock.advance(0.02)
    precondition(music.probes == 1 && music.reads == 1)
    for _ in 0..<50 { app.library.changed() }
    clock.advance(1.1)
    precondition(music.probes == 2 && music.reads == 1)
    let reversed = ["pl-7","pl-3","pl-1","al-6","al-5","al-4","pl-2","al-8"]
    music.libraryReply = (shelf(reversed, "original"), true)
    app.refresh(); try f.waitRead()
    clock.advance(0.2)
    precondition(ids() == original && stage.installs == 2 && music.artIDs.count == 12 && music.refreshedIDs == Array(original.prefix(6)))
    // 同数换两盘，只有这两盘需要取图。
    let replacement = ["pl-7","pl-3","pl-1","al-6","al-B","al-4","pl-A","al-8"]
    music.stamp = "changed"
    music.libraryReply = (shelf(replacement, "changed"), true)
    clock.advance(3)
    try f.waitRead()
    clock.advance(0.1)
    precondition(ids() == ["pl-1","pl-A","pl-3","al-4","al-B","al-6","pl-7","al-8"])
    precondition(music.artIDs.count == 14 && music.artIDs.suffix(2) == ["pl-A","al-B"])
    let updates = stage.installs
    app.powerChanged(Notification(name:NSWorkspace.willSleepNotification))
    clock.advance(600)
    app.powerChanged(Notification(name:NSWorkspace.didWakeNotification))
    clock.advance(0.1)
    precondition(stage.installs == updates && music.artIDs.count == 14 && music.probes == 3)
    app.dismiss()
    clock.advance(600)
    precondition(clock.count == 0 && music.probes == 3)
    app.summon()
    precondition(ids()[0] == "pl-1")
    try f.waitRead()
    precondition(ids() == replacement)
    // 只增加不删除时，新盘上首页，被借位的盘仍然能翻到。
    music.stamp = "plus"
    let more = replacement + ["al-C"]
    music.libraryReply = (shelf(more, "plus"), true)
    app.library.changed()
    clock.advance(1.1)
    try f.waitRead()
    let stable = ["pl-7","pl-3","pl-1","al-6","al-B","al-C","pl-A","al-8","al-4"]
    precondition(ids() == stable && Set(stable) == Set(more))
    music.stamp = nil
    let before = music.probes
    clock.advance(3.01)
    for _ in 0..<20 { app.library.changed() }
    clock.advance(5.9)
    precondition(music.probes == before+1)
    clock.advance(0.2)
    precondition(music.probes == before+2 && stage.message == nil)
    clock.advance(11.8)
    precondition(music.probes == before+2)
    music.stamp = "new"
    music.libraryReply = ("timeout", false)
    clock.advance(0.3)
    try f.waitRead()
    precondition(music.probes == before+3 && stage.message == nil && Set(ids()) == Set(more))
    music.libraryReply = (shelf(more, "new"), true)
    clock.advance(24)
    try f.waitRead()
    precondition(music.probes == before+4 && stage.message == nil)

    music.holdProbe = true
    clock.advance(3.1)
    let reads = music.reads
    precondition(music.probeAnswers.count == 1)
    app.dismiss()
    music.probeAnswers[0]("stale")
    clock.advance(600)
    precondition(music.reads == reads && music.cancelledReads == 1 && clock.count == 0)
    music.holdProbe = false
    music.isRunning = false
    let parked = music.probes
    app.summon(); try f.waitRead()
    app.library.returnedFromSettings()
    clock.advance(600)
    precondition(music.probes == parked && music.wakes == 0 && music.reads == reads && ids() == stable)
    music.isRunning = true
    music.holdRead = true
    music.stamp = "interrupted"
    clock.advance(3.1)
    precondition(music.readAnswers.count == 1)
    stage.onEvent?(.play(stage.tapes[0]))
    music.readAnswers[0](shelf([], "stale"), true)
    clock.advance(0.3)
    precondition(stage.state?.playing == true && music.cancelledReads == 2)
    app.playback.changed(.playing)
    clock.advance(600)
    precondition(music.probes == parked+1 && clock.count == 0 && ids() == stable)
    music.holdRead = false
    app.summon()
    try f.waitRead()
    let history = dir.appendingPathComponent("picks.json")
    let data = try Data(contentsOf: history)
    let recorded = try JSONDecoder().decode([TapePicks.Pick].self, from: data)
    let passed = try JSONDecoder().decode([String:[Int64]].self, from: music.lastPicks)
    precondition(recorded.count == 1 && passed == [more[0]: [recorded[0].time]])
    let rights = try FileManager.default.attributesOfItem(atPath: history.path)[.posixPermissions] as? Int
    precondition(rights == 0o600 && !String(decoding: data, as: UTF8.self).contains("曲集"))
    var picks = TapePicks()
    let now = TapePicks.now
    for i in 0..<140 { picks.append("pl-\(i)", at: now) }
    picks.append("bad-id", at: now)
    precondition(picks.records.count == 128 && picks.records.first?.id == "pl-12")
    let expired = TapePicks(try JSONEncoder().encode(picks.records), now: now+91*86_400_000)
    precondition(expired.records.isEmpty && picks.input(at: now-1) == Data("{}".utf8))
    let cold = Fixture(store: dir.appendingPathComponent("library.json"))
    cold.music.holdRead = true
    cold.app.summon()
    let limit = Date().addingTimeInterval(3)
    while cold.music.readAnswers.isEmpty {
        guard Date() < limit else { throw Failure("未能在读库前恢复缓存") }
        RunLoop.main.run(until: Date().addingTimeInterval(0.002))
    }
    precondition(cold.stage.tapes.map(\.id) == more && cold.music.lastPicks == music.lastPicks)
    var done = 0
    cold.app.beginQuit { done += 1 }
    cold.music.readAnswers[0](shelf([], "too-late"), true)
    cold.clock.advance(600)
    precondition(done == 1 && cold.clock.count == 0 && cold.stage.tapes.map(\.id) == more)
    app.dismiss()
    // 最分散的情况，每首歌是一张单曲。把后台解码、保位与缓存编码另行计时。
    let singles = (1...30_000).map { "al-\($0)" }
    let json = Data(shelf(singles, "huge").utf8)
    let prior = Shelf.decode(json)!.tapes
    let start = ProcessInfo.processInfo.systemUptime
    var next = Shelf.decode(json)!
    next.keepPlaces(prior)
    let copy = try JSONEncoder().encode(next)
    let items = next.tapes
    let elapsed = ProcessInfo.processInfo.systemUptime - start
    precondition(items.map(\.id) == singles && copy.count <= MusicScripts.limit)
    print("3 万张单曲，解码、保位、缓存编码和转磁带共 \(Int(1000*elapsed)) 毫秒，缓存 \(copy.count) 字节")
    print("自动更新通过，通知合并、排名冻结、局部补位、封面复用、离开取消、退避、缓存和选带记录均通过。模拟听歌和收起各 600 秒，资料库检查各 0 次")
}
