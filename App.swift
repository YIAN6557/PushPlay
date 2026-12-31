// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit
import Carbon.HIToolbox
import Network
import ServiceManagement
import iTunesLibrary

@MainActor final class App: NSObject, NSApplicationDelegate {
    let stage: StageControl, music: MusicService, audio: BeatSource, clock: AppClock
    let notes: AppNotices, library: AppLibrary, playback: AppPlayback
    var appearance: Appearance
    var item: NSStatusItem?, activeMenu: NSMenu?
    var unavailableKeys = Set<String>()
    private var hotKeys = [EventHotKeyRef](), handler: EventHandlerRef?, warnedKeys = false
    private let network = NWPathMonitor()
    private var returnedFrom: String?, suspension = Set<String>()
    private(set) var quitting = false, shown = false
    private var stopped: (() -> Void)?
    private var quitHidden = false, quitSilent = false

    init(stage: StageControl, music: MusicService, audio: BeatSource, appearance: Appearance,
         store: URL?, clock: AppClock? = nil) {
        let clock = clock ?? AppClock()
        self.stage = stage; self.music = music; self.audio = audio
        self.appearance = appearance; self.clock = clock
        notes = AppNotices(stage, clock)
        library = AppLibrary(music: music, stage: stage, notes: notes, clock: clock, store: store)
        playback = AppPlayback(stage: stage, music: music, audio: audio, notes: notes, clock: clock)
        super.init()
        playback.didSelect = { [weak library] id in library?.record(id) }
        stage.onEvent = { [weak self] event in self?.handle(event) }
    }

    static func launchedAtLogin(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let login = Self.launchedAtLogin(NSAppleEventManager.shared().currentAppleEvent)
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item = status
        status.button?.image = NSImage(systemSymbolName: "recordingtape", accessibilityDescription: "PushPlay")
        status.button?.target = self; status.button?.action = #selector(clicked)
        status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        let distributed = DistributedNotificationCenter.default(), workspace = NSWorkspace.shared.notificationCenter
        distributed.addObserver(self, selector: #selector(playerChanged), name: .init("com.apple.Music.playerInfo"),
                                object: nil, suspensionBehavior: .deliverImmediately)
        distributed.addObserver(self, selector: #selector(libraryChanged), name: .ITLibraryDidChange,
                                object: nil, suspensionBehavior: .deliverImmediately)
        workspace.addObserver(self, selector: #selector(appClosed), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(settingsLeft), name: NSWorkspace.didDeactivateApplicationNotification, object: nil)
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(powerChanged), name: name, object: nil)
        }
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            distributed.addObserver(self, selector: #selector(powerChanged), name: .init(name),
                                    object: nil, suspensionBehavior: .deliverImmediately)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(powerMode), name: .NSProcessInfoPowerStateDidChange, object: nil)
        network.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async { [weak self] in self?.networkChanged(path.status == .unsatisfied) }
        }
        network.start(queue: DispatchQueue(label: "pushplay.path"))
        registerHotKeys()
        start(atLogin: login)
        #if DEBUG
        debugActions(CommandLine.arguments)
        #endif
    }

    func start(atLogin: Bool) {
        stage.setFestival(appearance.festival)
        powerMode()
        if !atLogin { summon() }
    }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if stage.mode == .hidden { summon() }
        return false
    }

    @objc func summon() {
        guard !quitting else { return }
        if !warnedKeys && !unavailableKeys.isEmpty {
            let keys = unavailableKeys.sorted().map { "⌃⌥" + $0.uppercased() }.joined(separator: " / ")
            notes.show("shortcuts", "ok", .keys, detail: keys)
            warnedKeys = true
        }
        stage.summon()
    }

    @objc func refresh() { library.refresh() }
    @objc func dismiss() { if !quitting { stage.dismiss() } }
    private func control(_ command: String) {
        playback.command(command) { [weak self] in
            if let self, !shown { summon() }
        }
    }
    @objc func playPause() { control("playpause") }
    @objc func previous() { control("previous track") }
    @objc func next() { control("next track") }
    // 退出要等回执。从主队列里直接调用会把回执也堵住，所以先回到事件循环。
    @objc func quit() {
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated { if self?.quitting == false { NSApp.terminate(nil) } }
        }
    }

    private func setVisible(_ visible: Bool) {
        shown = visible
        notes.visible = visible && suspension.isEmpty
        if !visible { library.selecting(false) }
        library.setActive(notes.visible)
        playback.setVisible(visible)
    }

    private func handle(_ event: StageEvent) {
        guard !quitting else { return }
        switch event {
        case .shown:
            item?.button?.toolTip = nil
            setVisible(true)
        case .selecting(let value): library.selecting(value)
        case .covers(let ids): library.request(ids)
        case .hidden: setVisible(false)
        case .ready:
            stage.setFestival(appearance.festival)
            powerMode()
            if library.loaded { stage.setLibrary(library.items) }
            notes.render()
        case .play(let tape): playback.play(tape)
        case .previous: previous()
        case .next: next()
        case .playPause: playPause()
        case .menu(let point): showMenu(at: point)
        case .fix(let action): fix(notes.follow(action))
        case .failed:
            setVisible(false)
            item?.button?.toolTip = L("stageFailed")
            log("舞台启动失败")
        }
    }

    func networkChanged(_ offline: Bool) {
        guard !quitting, playback.offline != offline else { return }
        playback.offline = offline
        if offline { notes.show("offline", "network", .network) }
        else {
            notes.clear(.network)
            library.changed()
        }
    }

    @objc private func libraryChanged(_ n: Notification) { library.changed() }

    @objc private func playerChanged(_ n: Notification) {
        guard let raw = n.userInfo?["Player State"] as? String,
              let state = Playback.State(rawValue: raw.lowercased()) else { return }
        playback.changed(state)
    }

    @objc private func appClosed(_ n: Notification) {
        guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == "com.apple.Music" else { return }
        stage.musicClosed(app.processIdentifier)
        // 旧进程的迟到通知不能撤销新进程的播放。
        if !music.isRunning { playback.closedMusic() }
    }

    @objc private func powerMode() { stage.setLowPower(ProcessInfo.processInfo.isLowPowerModeEnabled) }

    // 解锁、回到会话、点亮屏幕可能乱序到达。
    @objc func powerChanged(_ n: Notification) {
        guard !quitting else { return }
        let wasActive = suspension.isEmpty
        switch n.name {
        case NSWorkspace.willSleepNotification: suspension.insert("sleep")
        case NSWorkspace.didWakeNotification: suspension.remove("sleep")
        case NSWorkspace.screensDidSleepNotification: suspension.insert("screen")
        case NSWorkspace.screensDidWakeNotification: suspension.remove("screen")
        case NSWorkspace.sessionDidResignActiveNotification: suspension.insert("session")
        case NSWorkspace.sessionDidBecomeActiveNotification: suspension.remove("session")
        case .init("com.apple.screenIsLocked"): suspension.insert("lock")
        case .init("com.apple.screenIsUnlocked"): suspension.remove("lock")
        default: return
        }
        guard wasActive != suspension.isEmpty else { return }
        notes.visible = shown && suspension.isEmpty
        library.setActive(notes.visible)
        playback.suspend(!suspension.isEmpty)
    }

    private func fix(_ action: String) {
        switch action {
        case "ok": break
        case "choose":
            if [.corner, .inserting, .parking].contains(stage.mode) { summon() }
        case "retryAudio": playback.retryAudio()
        case "login": SMAppService.openSystemSettingsLoginItems()
        case "audio": audioSettings()
        case "automation": openSettings("com.apple.preference.security?Privacy_Automation", for: action)
        case "network": openSettings("com.apple.Network-Settings.extension", for: action)
        case "music":
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music"),
                  NSWorkspace.shared.open(url) else { return notes.show("missing", "retry", .library) }
            returnedFrom = action
        case "retry", "reload": library.refresh()
        default: break
        }
    }

    @objc func audioSettings() {
        openSettings("com.apple.preference.security?Privacy_ScreenCapture", for: "audio")
    }

    private func openSettings(_ suffix: String, for reason: String) {
        if NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:" + suffix)!) ||
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app")) {
            returnedFrom = reason
        } else {
            notes.show("settingsFailed", reason, .menu)
            if !shown { summon() }
        }
    }

    @objc private func settingsLeft(_ n: Notification) {
        guard let reason = returnedFrom, !quitting,
              let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == (reason == "music" ? "com.apple.Music" : "com.apple.systempreferences") else { return }
        returnedFrom = nil
        if reason == "audio" { playback.retryAudio() }
        else if reason != "network" || !library.loaded { library.returnedFromSettings() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !quitting {
            network.cancel()
            beginQuit { DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate: true) } }
        }
        return .terminateLater
    }

    func beginQuit(_ done: @escaping () -> Void) {
        guard !quitting else { return }
        quitting = true; activeMenu?.cancelTracking()
        stopped = done
        notes.visible = false
        library.shutdown()
        playback.shutdown()
        clock.after(3, .quit) { [weak self] in self?.finishQuit(force: true) }
        music.hush { [weak self] in
            self?.quitSilent = true
            self?.finishQuit()
        }
        stage.quit { [weak self] in
            self?.quitHidden = true
            self?.finishQuit()
        }
    }

    private func finishQuit(force: Bool = false) {
        guard force || (quitHidden && quitSilent), let done = stopped else { return }
        stopped = nil
        clock.cancel(.quit)
        done()
    }

    func applicationWillTerminate(_ n: Notification) {
        music.stopAll()
        audio.shutdown()
        hotKeys.forEach { UnregisterEventHotKey($0) }
        if let handler { RemoveEventHandler(handler) }
    }

    private func registerHotKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
            var key = EventHotKeyID()
            guard let me, GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                            nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == 0x50504C59 else { return OSStatus(eventNotHandledErr) }
            let app = Unmanaged<App>.fromOpaque(me).takeUnretainedValue()
            // Carbon 键盘事件装在应用的主事件目标。
            return MainActor.assumeIsolated {
                switch key.id {
                case 1: app.summon()
                case 2: app.quit()
                default: return OSStatus(eventNotHandledErr)
                }
                return noErr
            }
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard installed == noErr else { unavailableKeys = ["p", "q"]; return log("快捷键监听失败 \(installed)") }
        for (code, name, id) in [(kVK_ANSI_P, "P", 1), (kVK_ANSI_Q, "Q", 2)] {
            var key: EventHotKeyRef?
            let r = RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x50504C59, id: UInt32(id)), GetApplicationEventTarget(), 0, &key)
            if r == noErr, let key { hotKeys.append(key) }
            else { unavailableKeys.insert(name.lowercased()) }
            log("快捷键 ⌃⌥\(name) \(r == noErr ? "好" : "注册失败 \(r)")")
        }
    }

    #if DEBUG
    // 只接受固定操作。回车走当前舞台的键盘处理。
    func debugActions(_ args: [String]) {
        for i in args.indices where args[i] == "--do" && i + 1 < args.count {
            let parts = args[i + 1].split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let delay = Double(parts[0]), (0...86400).contains(delay) else { continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, !quitting else { return }
                switch parts[1] {
                case "summon": summon()
                case "dismiss": dismiss()
                case "refresh": refresh()
                case "next": next()
                case "previous": previous()
                case "playpause": playPause()
                case "festival": toggleFestival()
                case "enter":
                    if stage.mode == .select, let window = NSApp?.keyWindow ?? NSApp?.windows.first(where: { $0.isVisible && $0.canBecomeKey }),
                       let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                timestamp: clock.now, windowNumber: window.windowNumber,
                                                context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                                isARepeat: false, keyCode: UInt16(kVK_Return)) { window.sendEvent(e) }
                case "quit": if NSApp != nil { quit() }
                #if !T3_STUB
                case "dizzy": (stage as? Stage)?.startDizzy()
                case "firework":
                    if appearance.festival { (stage as? Stage)?.fireworkDue = .any } else { toggleFestival() }
                case let name where name.hasPrefix("tape"):
                    if stage.mode == .select, let n = Int(name.dropFirst(4)), (1...6).contains(n) { (stage as? Stage)?.tap(.tape(n - 1)) }
                #endif
                default: break
                }
            }
        }
    }
    #endif
}
