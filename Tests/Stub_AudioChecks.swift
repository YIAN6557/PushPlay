// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import CoreAudio
import Synchronization

// 模拟进程、设备和回调。所有输入都在内存中生成，不访问音频设备。
private final class VirtualOutput: Sendable {
    struct State {
        var route: MusicRoute?
        var polls = 0, starts = 0, closes = 0
        var stall = false
    }
    let state = Mutex(State())
    var starts: Int { state.withLock { $0.starts } }
    var closes: Int { state.withLock { $0.closes } }
    var polls: Int { state.withLock { $0.polls } }
    func current() -> MusicRoute? { state.withLock { $0.polls += 1; return $0.route } }
    func switchTo(_ device: UInt32?, _ rate: Double = 48000, pid: UInt32 = 12) {
        state.withLock {
            $0.route = device.map { MusicRoute(processes: [pid], devices: [$0], rates: [rate]) }
        }
    }

    final class Tap: AudioTap {
        let output: VirtualOutput, device: UInt32
        init(_ output: VirtualOutput, _ route: MusicRoute) {
            self.output = output; device = route.devices[0]
        }
        var health: (age: Double, steady: Bool) {
            output.state.withLock { $0.stall ? (3, false) : (0, true) }
        }
        func start(_ bridge: PulseBridge) throws {
            output.state.withLock {
                precondition($0.starts == $0.closes, "两个设备同时监听")
                $0.starts += 1
            }
            if device == 3 { throw CaptureError("拒绝", kAudioDevicePermissionsError) }
            if device == 4 { throw CaptureError("故障", -1) }
            bridge.submit(Pulse(level: 0.8, live: true))
        }
        func close() {
            output.state.withLock {
                precondition($0.starts == $0.closes + 1, "设备重复关闭")
                $0.closes += 1
            }
        }
    }
}

@MainActor private func checkReconnect() {
    let output = VirtualOutput()
    var warnings = [Bool](), received = [Bool]()
    let audio = MusicAudio(current: { output.current() }, makeTap: { VirtualOutput.Tap(output, $0) },
                           interval: .milliseconds(4)) { pulse in
        precondition(Thread.isMainThread)
        received.append(pulse.live)
    }
    audio.onFailure = { denied in precondition(Thread.isMainThread); warnings.append(denied) }
    func wait(_ label: String, _ test: () -> Bool) {
        let deadline = Date().addingTimeInterval(2)
        while !test() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.003))
        }
        precondition(test(), label)
    }
    func noQueries() {
        let p = output.polls
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        precondition(p == output.polls, "暂停后仍在查设备")
    }

    audio.setActive(false); noQueries()
    audio.setActive(true); audio.setActive(true)
    wait("没有进程输出") { warnings == [false] && output.starts == 0 && received == [false] }
    output.switchTo(1)
    wait("恢复输出") { output.starts == 1 && received.last == true }
    output.switchTo(2)
    wait("换耳机") { output.starts == 2 }
    output.switchTo(2, 44100)
    wait("输出采样率变化") { output.starts == 3 }
    output.switchTo(2, 44100, pid: 45)
    wait("音乐进程重开") { output.starts == 4 }
    output.switchTo(nil)
    wait("进程结束后清空") { output.closes == 4 && received.last == false }
    output.switchTo(3)
    wait("拒绝音频权限") { warnings.last == true && output.closes == 5 }
    noQueries()
    audio.setActive(false); audio.setActive(true)
    noQueries()
    output.switchTo(4)
    audio.allowRetry()
    wait("设置返回后启动失败，只补试一次") { output.closes == 7 && warnings.last == false }
    let failures = warnings.count
    output.switchTo(5)
    wait("换输出后重建") { output.starts == 8 && received.last == true }
    output.state.withLock { $0.stall = true }
    wait("断流只补试一次") { output.closes == 9 && warnings.count == failures + 1 && received.last == false }
    let polls = output.polls
    wait("断流后继续查新输出") { output.polls > polls + 5 }
    precondition(output.starts == 9)
    output.state.withLock { $0.stall = false }
    audio.allowRetry()
    wait("手动重试") { output.starts == 10 && received.last == true }
    audio.setActive(false)
    wait("收起停采样") { output.closes == 10 }
    noQueries()
    let count = received.count
    for _ in 0..<500 { audio.setActive(true); audio.setActive(false) }
    audio.shutdown(); audio.shutdown(); audio.setActive(true)
    noQueries()
    precondition(output.starts == output.closes && received.count == count)
    print("音频无输出、换耳机、采样率、进程切换、拒权、断流、重试、开关 500 次和退出通过")
}

@MainActor private func checkAudioPipe() {
    let queue = DispatchQueue(label: "test.spectrum")
    let pipe = AudioPipe(rate: 48000, queue: queue)
    let ready = DispatchSemaphore(value: 0)
    var pulses = [Pulse]()
    pipe.emit = { p in pulses.append(p); ready.signal() }
    var samples = [Float](repeating: 0, count: 800)
    func copy(_ size: UInt32, _ channels: UInt32 = 1, _ host: UInt64 = 0) {
        samples.withUnsafeMutableBytes { bytes in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: channels, mDataByteSize: size, mData: bytes.baseAddress))
            var time = AudioTimeStamp()
            if host != 0 { time.mFlags = .hostTimeValid; time.mHostTime = host }
            pipe.copy(&list, time)
        }
    }
    // 模拟分析来不及处理，覆盖非法输入、满队列丢包和恢复。
    queue.suspend()
    copy(0); copy(3200, 2); copy(3199)
    for _ in 0..<16 { copy(3200) }
    queue.resume()
    for _ in 0..<8 { precondition(ready.wait(timeout: .now() + 2) == .success) }
    queue.sync { precondition(pulses.count == 8 && pulses.allSatisfy { !$0.live && $0.level == 0 }) }
    samples = (0..<800).map { Float(sin(2 * .pi * 90 * Double($0) / 48000)) }
    let stamp = Date().timeIntervalSince1970 * 1000
    copy(3200, 1, AudioGetCurrentHostTime())
    precondition(ready.wait(timeout: .now() + 2) == .success)
    queue.sync {
        pipe.close()
        precondition(pulses.count == 9 && pulses[8].live && abs(pulses[8].stamp - stamp - 1000/60) < 5)
    }
    copy(3200)
    precondition(ready.wait(timeout: .now() + 0.02) == .timedOut)

    var main = [Pulse]()
    let bridge = PulseBridge { main.append($0) }
    var peak = pulses[8]
    peak.stamp = 1000
    bridge.submit(peak)
    bridge.submit(Pulse(level: 0.1, stamp: 1017, live: true))
    bridge.submit(Pulse(stamp: 1034))
    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    precondition(main.count == 1 && main[0].level == peak.level && main[0].stamp == 1017)
    bridge.submit(peak)
    bridge.submit(Pulse(level: 0.1, stamp: 1200, live: true))
    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    precondition(main.count == 2 && main[1].level == 0.1)
    bridge.submit(peak)
    bridge.quiet()
    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    bridge.quiet()
    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    precondition(main.count == 3 && !main[2].live && main[2].bpm == 0)
    bridge.submit(peak); bridge.close()
    RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    precondition(main.count == 3)
    print("非法音频包、积压、采样时间、主线程峰值合并、静音去重、关停丢弃通过")
}

private func checkBands() {
    for rate in [44100.0, 48000, 96000] {
        for (index, hz) in [90.0, 930, 6500].enumerated() {
            let spectrum = Spectrum(sampleRate: rate)
            let tone = (0..<Int(rate)).map { Float(0.3 * sin(2 * .pi * hz * Double($0) / rate)) }
            var frames = 0
            tone.withUnsafeBufferPointer { buffer in
                spectrum.push(buffer) { p, end in
                    frames += 1
                    let bands = [p.low, p.mid, p.high]
                    precondition(p.live && p.bars.count == 24 && bands[index] == bands.max())
                    precondition(end == frames * Int(rate / 60) && p.energy.isFinite)
                }
            }
            precondition(frames == 60)
            var silence = [Float](repeating: 0, count: Int(rate))
            silence[0] = .nan; silence[1] = .infinity
            silence.withUnsafeBufferPointer { buffer in
                spectrum.push(buffer) { p, _ in
                    precondition(!p.live && p.bpm == 0 && p.level + p.energy + p.low + p.mid + p.high == 0)
                    precondition(p.bars.allSatisfy { $0 == 0 })
                }
            }
        }
    }
    print("44.1、48、96 千赫低中高三频段、24 柱、静音及无效采样通过")
}

private func checkTempo() {
    // 分块长短不断变化，校验每帧的时间、速度和频谱。
    for (rate, bpm) in [(44100.0, 72.0), (48000, 96.7), (96000,157)] {
        let pulse = Spectrum(sampleRate: rate)
        let whole = Spectrum(sampleRate: rate)
        let period = 60.0 / bpm
        var data = [Float](repeating: 0, count: Int(12*period*rate))
        for i in data.indices {
            let t = Double(i) / rate
            let age = t.truncatingRemainder(dividingBy: period)
            let amp = bpm < 80 ? 0.012 : 0.8
            data[i] = Float(amp * (exp(-15 * age) * sin(2 * .pi * 73 * age) + 0.06 * sin(2 * .pi * 440 * t)))
        }
        var p = Pulse(), frames = 0
        var expected = [(Pulse,Int)]()
        data.withUnsafeBufferPointer { buffer in
            whole.push(buffer) { expected.append(($0,$1)) }
            var i = 0, j = 0
            while i < buffer.count {
                let end = min(buffer.count, i + [1,255,1024,177,4096,23][j % 6])
                pulse.push(.init(rebasing: buffer[i..<end])) { f, offset in
                    let ref = expected[frames]
                    precondition(f.beat >= p.beat)
                    precondition(ref.0.bars == f.bars && ref.0.bpm == f.bpm && ref.1 == i + offset)
                    p = f
                    frames += 1
                }
                i = end; j += 1
            }
        }
        print("测试速度", bpm, p.bpm, "帧数", frames, "采样率", rate)
        precondition(frames == expected.count && abs(p.bpm - bpm) < 1.25)
    }
}

private func audioStress() {
    let beat = (0..<24000).map { i -> Float in
        let t = Double(i) / 48000
        return Float(0.7 * exp(-15 * t) * sin(2 * .pi * 73 * t) + 0.09 * sin(2 * .pi * 440 * t))
    }
    let spectrum = Spectrum(sampleRate: 48000)
    var frames = 0, last = 0.0
    let start = clock()
    var rss = [Int]()
    beat.withUnsafeBufferPointer { data in
        for i in 1...21600 {
            spectrum.push(data) { p, _ in
                frames += 1
                precondition(p.live && p.beat >= last && (0...1).contains(p.energy))
                if i > 8 { precondition(abs(p.bpm - 120) < 0.2) }
                last = p.beat
            }
            if i % 7200 == 0 {
                var usage = rusage()
                precondition(getrusage(RUSAGE_SELF, &usage) == 0)
                rss.append(usage.ru_maxrss)
            }
        }
    }
    let seconds = Double(clock() - start) / Double(CLOCKS_PER_SEC)
    precondition(frames == 648000 && abs(last - 21600) < 4)
    print(String(format: "3 小时合成鼓点，%d 帧，分析用时 %.2f CPU 秒，每小时进程常驻内存峰值（字节）", frames, seconds), rss)
}

@MainActor func checkAudio() throws {
    checkBands()
    checkTempo()
    checkAudioPipe()
    checkReconnect()
    audioStress()
}
