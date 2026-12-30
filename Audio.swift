// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import CoreAudio
import Security
import Synchronization

private let audioSystem = AudioObjectID(kAudioObjectSystemObject)
private func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

private func property<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
    var a = address(selector), value = initial, size = UInt32(MemoryLayout<T>.size)
    let result = withUnsafeMutableBytes(of: &value) { AudioObjectGetPropertyData(object, &a, 0, nil, &size, $0.baseAddress!) }
    return result == noErr && size == MemoryLayout<T>.size ? value : nil
}

private func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                     _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
    var a = address(selector, scope), bytes: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &a, 0, nil, &bytes) == noErr, bytes > 0 else { return [] }
    let stride = MemoryLayout<AudioObjectID>.stride
    guard Int(bytes) % stride == 0 else { return [] }
    var list = [AudioObjectID](repeating: 0, count: Int(bytes) / stride)
    guard AudioObjectGetPropertyData(object, &a, 0, nil, &bytes, &list) == noErr else { return [] }
    return list.prefix(Int(bytes) / stride).filter { $0 != kAudioObjectUnknown }.sorted()
}

private func stringProperty(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var a = address(selector), value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout.size(ofValue: value))
    guard AudioObjectGetPropertyData(object, &a, 0, nil, &size, &value) == noErr else { return nil }
    return value?.takeRetainedValue() as String?
}

// 只接受「音乐」本身和它包内独立的声音进程。共享系统服务不在名单里。
struct MusicRoute: Equatable {
    let processes: [AudioObjectID]
    let devices: [AudioObjectID]
    let rates: [Double]

    private static func belongsToMusic(_ object: AudioObjectID, pid: pid_t) -> Bool {
        var code: SecCode?, file: SecStaticCode?, url: CFURL?
        let attributes = [kSecGuestAttributePid: pid] as CFDictionary
        guard pid > 0, SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == noErr, let code,
              SecCodeCopyStaticCode(code, [], &file) == noErr, let file,
              SecCodeCopyPath(file, [], &url) == noErr, let url else { return false }
        let root = "/System/Applications/Music.app", path = (url as URL).standardizedFileURL.path
        if path == root { return stringProperty(object, kAudioProcessPropertyBundleID) == "com.apple.Music" }
        return path.hasPrefix(root + "/Contents/")
    }

    static func current() -> MusicRoute? {
        var ids = [AudioObjectID](), devices = Set<AudioObjectID>()
        for id in objects(audioSystem, kAudioHardwarePropertyProcessObjectList) {
            guard property(id, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1,
                  let pid = property(id, kAudioProcessPropertyPID, pid_t(0)), belongsToMusic(id, pid: pid) else { continue }
            ids.append(id)
            devices.formUnion(objects(id, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput))
        }
        guard !ids.isEmpty else { return nil }
        if let out = property(audioSystem, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)),
           out != kAudioObjectUnknown { devices.insert(out) }
        let outputs = devices.sorted()
        let rates = outputs.map { id in
            let rate = property(id, kAudioDevicePropertyNominalSampleRate, 0.0) ?? 0
            return rate.isFinite ? rate : 0
        }
        return MusicRoute(processes: ids, devices: outputs, rates: rates)
    }
}

// 单写单读。实时回调只往预分配的空格复制，不等分析和绘制。
final class AudioPipe {
    private final class Block {
        let data = UnsafeMutablePointer<Float>.allocate(capacity: AudioPipe.capacity)
        var count = 0, host: UInt64 = 0
        deinit { data.deallocate() }
    }
    private static let capacity = 8192
    private let blocks = (0..<8).map { _ in Block() }
    private let written = Atomic<Int>(0), read = Atomic<Int>(0)
    private let signal: DispatchSourceUserDataAdd
    private let rate: Double
    private var spectrum: Spectrum?
    private let closed = Atomic<Bool>(false)
    var emit: ((Pulse) -> Void)?

    init(rate: Double, queue: DispatchQueue) {
        self.rate = rate
        signal = DispatchSource.makeUserDataAddSource(queue: queue)
        signal.setEventHandler { [weak self] in self?.drain() }
        signal.resume()
    }

    func copy(_ input: UnsafePointer<AudioBufferList>, _ time: AudioTimeStamp) {
        guard !closed.load(ordering: .acquiring), input.pointee.mNumberBuffers == 1 else { return }
        let buffer = input.pointee.mBuffers
        let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride
        guard buffer.mNumberChannels == 1, let source = buffer.mData,
              count > 0, count <= Self.capacity, count * 4 == buffer.mDataByteSize else { return }
        let index = written.load(ordering: .relaxed)
        guard index - read.load(ordering: .acquiring) < blocks.count else { return }
        let block = blocks[index % blocks.count]
        block.data.update(from: source.assumingMemoryBound(to: Float.self), count: count)
        block.count = count
        block.host = time.mFlags.contains(.hostTimeValid) ? time.mHostTime : 0
        written.store(index + 1, ordering: .releasing)
        signal.add(data: 1)
    }

    private func drain() {
        var index = read.load(ordering: .relaxed)
        let end = written.load(ordering: .acquiring)
        while index < end {
            let block = blocks[index % blocks.count]
            if spectrum == nil { spectrum = Spectrum(sampleRate: rate, bufferSize: block.count) }
            // HAL 标的是缓冲首样。按每帧实际消费的采样数换算到同一时钟。
            let now = Double(AudioConvertHostTimeToNanos(AudioGetCurrentHostTime()))
            let host = Double(AudioConvertHostTimeToNanos(block.host))
            let first = Date().timeIntervalSince1970 * 1000 + (host - now) / 1e6
            spectrum?.push(.init(start: block.data, count: block.count)) { frame, offset in
                var pulse = frame
                if block.host != 0 { pulse.stamp = first + Double(offset) * 1000 / rate }
                emit?(pulse)
            }
            index += 1
            read.store(index, ordering: .releasing)
        }
    }

    func close() { closed.store(true, ordering: .releasing); signal.cancel(); emit = nil; spectrum = nil }
}

struct CaptureError: Error {
    var operation: String
    var status: OSStatus
    init(_ operation: String, _ status: OSStatus) { self.operation = operation; self.status = status }
    var permission: Bool { status == kAudioDevicePermissionsError || status == -54 || status == 0x7065726d }
}

protocol AudioTap: AnyObject {
    var health: (age: Double, steady: Bool) { get }
    func start(_ bridge: PulseBridge) throws
    func close()
}

private final class MusicTap: AudioTap {
    private var tap = AudioObjectID(0), device = AudioObjectID(0), io: AudioDeviceIOProcID?
    private var pipe: AudioPipe?, running = false
    private let route: MusicRoute
    private let analysis = DispatchQueue(label: "pushplay.spectrum", qos: .userInitiated)
    private var startTime = 0.0, lastFrame = 0.0
    var health: (age: Double, steady: Bool) {
        analysis.sync { (ProcessInfo.processInfo.systemUptime - lastFrame, lastFrame - startTime >= 1) }
    }

    init(_ route: MusicRoute) { self.route = route }

    func start(_ bridge: PulseBridge) throws {
        func check(_ status: OSStatus, _ operation: String) throws {
            if status != noErr { throw CaptureError(operation, status) }
        }
        guard !route.processes.isEmpty else { throw CaptureError("没有音乐进程", -1) }
        let description = CATapDescription(monoMixdownOfProcesses: route.processes)
        description.name = "PushPlay"
        description.isPrivate = true
        description.isExclusive = false
        description.muteBehavior = .unmuted
        #if compiler(>=6.2)
        if #available(macOS 26, *) { description.isProcessRestoreEnabled = false }
        #endif
        if bridge.closed { return }
        try check(AudioHardwareCreateProcessTap(description, &tap), "创建进程监听")
        if bridge.closed { return }
        guard let uid = stringProperty(tap, kAudioTapPropertyUID),
              let format = property(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription()),
              format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32, format.mChannelsPerFrame == 1, format.mBytesPerFrame == 4,
              (8000...384000).contains(format.mSampleRate) else { throw CaptureError("读取单声道格式", -1) }

        // 只有 tap，没有实体输入、输出或主设备。
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "PushPlay",
            kAudioAggregateDeviceUIDKey: "local.pushplay.music." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: 1, kAudioAggregateDeviceTapAutoStartKey: 0,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: uid]]
        ]
        try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &device), "创建私有聚合设备")
        let actual = property(device, kAudioDevicePropertyNominalSampleRate, 0.0) ?? 0
        let rate = (8000...384000).contains(actual) ? actual : format.mSampleRate
        let stream = AudioPipe(rate: rate, queue: analysis)
        pipe = stream
        stream.emit = { [weak self] pulse in
            self?.lastFrame = ProcessInfo.processInfo.systemUptime
            bridge.submit(pulse)
        }
        try check(AudioDeviceCreateIOProcIDWithBlock(&io, device, nil) { _, input, time, _, _ in
            stream.copy(input, time.pointee)
        }, "安装音频回调")
        guard let io else { throw CaptureError("缺少音频回调", -1) }
        if bridge.closed { return }
        startTime = ProcessInfo.processInfo.systemUptime; lastFrame = startTime
        try check(AudioDeviceStart(device, io), "开始监听")
        running = true
        log("听歌 已接入音乐 \(route.processes.count) 个进程，\(Int(rate)) Hz")
    }

    func close() {
        func release(_ result: OSStatus, _ step: String) {
            if result != noErr { log("听歌 \(step)失败 \(result)") }
        }
        if let io {
            if running { release(AudioDeviceStop(device, io), "停止") }
            release(AudioDeviceDestroyIOProcID(device, io), "拆回调")
            self.io = nil
        }
        analysis.sync { pipe?.close(); pipe = nil }
        if device != 0 { release(AudioHardwareDestroyAggregateDevice(device), "移除聚合设备"); device = 0 }
        if tap != 0 { release(AudioHardwareDestroyProcessTap(tap), "移除监听"); tap = 0 }
        running = false
    }
}

// 主线程只开关会话。查设备、拆旧监听、重连依次排队。
@MainActor final class MusicAudio {
    var onFailure: ((Bool) -> Void)?
    private let queue = DispatchQueue(label: "pushplay.audio", qos: .userInitiated)
    private let session: Mutex<AudioSession>
    private let interval: DispatchTimeInterval
    private let send: @MainActor @Sendable (Pulse) -> Void
    private var bridge: PulseBridge?, finished = false

    convenience init(send: @escaping @MainActor @Sendable (Pulse) -> Void) {
        self.init(current: { MusicRoute.current() }, makeTap: { MusicTap($0) }, interval: .seconds(1), send: send)
    }

    init(current: @escaping @Sendable () -> MusicRoute?, makeTap: @escaping @Sendable (MusicRoute) -> AudioTap,
         interval: DispatchTimeInterval, send: @escaping @MainActor @Sendable (Pulse) -> Void) {
        session = Mutex(AudioSession(current: current, makeTap: makeTap))
        self.interval = interval; self.send = send
    }

    func setActive(_ value: Bool) {
        guard !finished, value != (bridge != nil) else { return }
        bridge?.close()
        bridge = value ? PulseBridge(send: send) : nil
        queue.async { [self, bridge] in
            dispatchPrecondition(condition: .onQueue(queue))
            session.withLock { $0.stop() }
            guard let bridge, !bridge.closed else { return }
            bridge.quiet()
            if session.withLock({ $0.denied }) { warn(bridge, true); return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            session.withLock { $0.timer = timer }
            timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(100))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                dispatchPrecondition(condition: .onQueue(queue))
                session.withLock { $0.connect(bridge, warn: self.warn) }
            }
            timer.resume()
        }
    }

    func allowRetry() {
        guard !finished else { return }
        queue.async { [self] in session.withLock { $0.denied = false } }
        if bridge != nil { setActive(false); setActive(true) }
    }

    func shutdown() {
        guard !finished else { return }
        setActive(false)
        finished = true
        // 系统的设备调用可能还在等人回答权限，退出不能无限等它。
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        _ = done.wait(timeout: .now() + 0.5)
    }

    nonisolated private func warn(_ bridge: PulseBridge, _ permission: Bool) {
        DispatchQueue.main.async { [weak self] in
            if !bridge.closed { self?.onFailure?(permission) }
        }
    }
}

// 设备状态只在音频队列访问，不给实时回调加锁。
private struct AudioSession {
    var capture: AudioTap?, timer: DispatchSourceTimer?
    var denied = false, route: MusicRoute?, failures = 0, missing = 0
    let current: @Sendable () -> MusicRoute?, makeTap: @Sendable (MusicRoute) -> AudioTap

    mutating func stop() {
        timer?.cancel(); timer = nil
        capture?.close(); capture = nil
        route = nil; failures = 0; missing = 0
    }

    mutating func connect(_ bridge: PulseBridge, warn: (PulseBridge, Bool) -> Void) {
        guard !bridge.closed, !denied else { return }
        let next = current()
        if next != route {
            capture?.close(); capture = nil
            route = next; failures = 0; missing = 0
            bridge.quiet()
        }
        guard let route, !route.processes.isEmpty else {
            missing += 1
            if missing == 5 { warn(bridge, false) }
            return
        }
        if let capture {
            let health = capture.health
            if health.steady { failures = 0 }
            guard health.age >= 2 else { return }
            capture.close(); self.capture = nil
            bridge.quiet()
            failures += 1
            if failures == 2 { warn(bridge, false) }
        }
        // 同一输出只补试一次。换设备、进程重开或设置返回后才再试。
        guard !bridge.closed, failures < 2 else { return }
        let tap = makeTap(route)
        do {
            try tap.start(bridge)
            if bridge.closed { tap.close() }
            else { capture = tap }
        } catch {
            tap.close()
            failures += 1
            if let e = error as? CaptureError {
                denied = e.permission
                log("听歌 \(e.operation)失败 \(e.status)")
            }
            if denied || failures == 2 { warn(bridge, denied) }
            if denied { stop() }
        }
    }
}

// 绘制忙时只排一次主线程回调。短鼓点保留峰值，设备断线马上丢掉旧帧。
final class PulseBridge: Sendable {
    private let send: @MainActor @Sendable (Pulse) -> Void
    private struct State {
        var pending: Pulse?, first = 0.0, stopped = false, silent = false
    }
    private let state = Mutex(State())
    var closed: Bool { state.withLock { $0.stopped } }

    init(send: @escaping @MainActor @Sendable (Pulse) -> Void) { self.send = send }

    func close() { state.withLock { $0.stopped = true; $0.pending = nil } }
    func quiet() { submit(Pulse(bpm: 0), interrupt: true) }

    func submit(_ frame: Pulse, interrupt: Bool = false) {
        let start = state.withLock { s in
            guard !s.stopped, frame.live || !s.silent else { return false }
            let stamp = frame.stamp == 0 ? Date().timeIntervalSince1970 * 1000 : frame.stamp
            var p = frame
            if !interrupt, let old = s.pending, old.live, abs(s.first - stamp) < 80 {
                // 同一大缓冲可能紧接着有静音帧，别抹掉还没画的鼓点。
                guard p.live else { return false }
                p.level = max(p.level, old.level); p.energy = max(p.energy, old.energy)
                p.low = max(p.low, old.low); p.mid = max(p.mid, old.mid); p.high = max(p.high, old.high)
                for i in p.bars.indices { p.bars[i] = max(p.bars[i], old.bars[i]) }
            } else { s.first = stamp }
            s.silent = !frame.live
            let start = s.pending == nil
            s.pending = p
            return start
        }
        if start {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let pulse = state.withLock { s in defer { s.pending = nil }; return s.pending }
                if let pulse { send(pulse) }
            }
        }
    }
}
