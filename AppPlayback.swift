// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation

// 舞台事件、播放回执和系统通知都在主线程汇合。换带和查询分别编号。
@MainActor final class AppPlayback {
    private let stage: StageControl, music: MusicService, audio: BeatSource, notes: AppNotices, clock: AppClock
    private var revision = 0, query = 0, lastCommand = -Double.infinity
    private var starting = false, waitingSince: Double?, pausedAt: Double?, acceptedAt: Double?
    private var sampling = false, visible = false, suspended = false, closing = false
    private var warned = false, missingStatus = 0
    private(set) var hasTape = false
    var didSelect: ((String) -> Void)?
    private var selected: String?
    var offline = false

    init(stage: StageControl, music: MusicService, audio: BeatSource, notes: AppNotices, clock: AppClock) {
        self.stage = stage; self.music = music; self.audio = audio; self.notes = notes; self.clock = clock
        audio.onFailure = { [weak self] denied in
            guard let self, sampling, !warned else { return }
            warned = true
            notes.show(denied ? "listenDenied" : "audioLost", denied ? "audio" : "retryAudio", .sound)
        }
    }

    func retryAudio() {
        warned = false
        notes.clear(.sound)
        audio.allowRetry()
    }

    private func sound(_ playing: Bool) {
        let on = playing && visible && !suspended && !closing
        guard on != sampling else { return }
        sampling = on
        audio.setActive(on)
        if !on { stage.receive(Pulse()) }
    }

    func setVisible(_ value: Bool) {
        visible = value
        if !value { sound(false) }
        else if hasTape { check(after: 0) }
    }

    func suspend(_ value: Bool) {
        guard value != suspended else { return }
        suspended = value
        if value {
            pausedAt = clock.now
            cancelCheck()
            cancelTimers()
            sound(false)
        } else {
            if let start = waitingSince, let pause = pausedAt {
                waitingSince = start + clock.now - pause
                armTimers()
            }
            if let start = acceptedAt, let pause = pausedAt { acceptedAt = start + clock.now - pause }
            pausedAt = nil
            if hasTape { check(after: 0) }
        }
    }

    private func cancelCheck() {
        query += 1
        clock.cancel(.status)
    }

    private func cancelTimers() {
        clock.cancel(.slow)
        clock.cancel(.timeout)
    }

    private func loaded() {
        waitingSince = nil
        acceptedAt = nil
        cancelTimers()
        notes.clear(.slow)
    }

    // 计时独立于查询，重复的通知不会把超时往后推。
    private func armTimers() {
        guard let start = waitingSince, !suspended else { return }
        let elapsed = clock.now - start
        clock.after(max(0, 8 - elapsed), .slow) { [weak self] in self?.notes.show("slow", "choose", .slow) }
        clock.after(max(0, 45 - elapsed), .timeout) { [weak self] in
            guard let self, hasTape else { return }
            music.cancelPlay()
            finish("timeout")
        }
    }

    private func beginLoading() {
        sound(false)
        if waitingSince == nil {
            waitingSince = clock.now
            stage.loading()
            armTimers()
        }
    }

    func play(_ item: TapeItem) {
        guard !closing else { return }
        revision += 1
        let token = revision
        cancelCheck()
        loaded()
        notes.clear(.playback)
        starting = true
        selected = item.id
        hasTape = true
        missingStatus = 0
        beginLoading()
        music.play(item.id) { [weak self] result, ok in
            guard let self, !closing, token == revision else { return }
            starting = false
            guard ok else { return finish(result) }
            // 交接宽限从回执算，慢载和超时仍从第一次选带算。
            acceptedAt = pausedAt ?? clock.now
            check(after: 0.15)
        }
    }

    func command(_ line: String, failed: @escaping () -> Void) {
        guard !closing, clock.now - lastCommand >= 0.18 else { return }
        lastCommand = clock.now
        let token = revision
        music.command(line) { [weak self] error in
            guard let self, !closing, token == revision else { return }
            guard let error else { return check(after: 0.15) }
            switch error {
            case "cancelled": return
            case "denied": notes.show(error, "automation", .menu)
            case "missing", "launch": notes.show(error, "retry", .menu)
            default: notes.show("controlFailed", "music", .menu)
            }
            failed()
        }
    }

    func changed(_ state: Playback.State) {
        guard hasTape, !starting, !closing, !suspended else { return }
        if state != .playing { sound(false) }
        // 曲间有短促的停止通知，等新曲就位再查归属。
        check(after: state == .stopped ? 1.2 : 0.1, stopped: state == .stopped)
    }

    func closedMusic() {
        guard hasTape, !closing else { return }
        music.disown()
        finish(waitingSince == nil ? "finished" : "launch")
    }

    private func check(after delay: Double, stopped: Bool = false) {
        guard hasTape, !starting, !closing, !suspended else { return }
        cancelCheck()
        let token = query
        clock.after(delay, .status) { [weak self] in
            guard let self, token == query else { return }
            music.playback { [weak self] info in
                guard let self, token == query, !closing else { return }
                accept(info, stopped: stopped)
            }
        }
    }

    private func accept(_ info: Playback?, stopped: Bool) {
        guard let info else {
            if music.playbackError == "denied" { return finish("denied") }
            missingStatus += 1
            if waitingSince == nil && missingStatus >= 3 { return finish("controlFailed") }
            return check(after: 0.8)
        }
        missingStatus = 0
        switch info.state {
        case .failed: finish("failed")
        case .stopped:
            guard stopped else { return check(after: 1.2, stopped: true) }
            music.disown()
            finish(waitingSince == nil ? "finished" : "failed")
        case .playing, .paused:
            if info.owned == false {
                // 刚发出播放时，「音乐」可能还在报告上一盘。
                if let start = acceptedAt, clock.now - start < 1.2 { return check(after: 0.5) }
                music.disown()
                return finish("external")
            }
            if info.state == .playing && (info.owned == nil || (info.position ?? 0) <= 0.05) {
                beginLoading()
                return check(after: 0.8)
            }
            loaded()
            // 每次选带只记首次确认出声，暂停继续、切歌和失败不重复算。
            if info.state == .playing, info.owned == true, let id = selected {
                selected = nil
                didSelect?(id)
            }
            sound(info.state == .playing)
            stage.nowPlaying(NowPlaying(playing: info.state == .playing, title: info.title ?? "", artist: info.artist ?? ""))
        }
    }

    private func finish(_ reason: String) {
        revision += 1
        cancelCheck()
        loaded()
        sound(false)
        hasTape = false
        selected = nil
        starting = false
        stage.ended()
        let key = offline && ["failed", "timeout"].contains(reason) ? "offline" : reason
        switch key {
        case "denied": notes.show(key, "automation", .playback)
        case "removed": notes.show(key, "reload", .playback)
        case "missing", "launch": notes.show(key, "retry", .playback)
        case "ambiguous", "edited": notes.show(key, "ok", .playback)
        case "finished", "timeout", "external": notes.show(key, "choose", .playback)
        case "offline": notes.show(key, "network", .playback)
        case "controlFailed": notes.show(key, "music", .playback)
        default: notes.show("failed", "music", .playback)
        }
    }

    func shutdown() {
        closing = true
        revision += 1
        cancelCheck()
        cancelTimers()
        sound(false)
    }
}
