// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import simd

// 与 SpectrumFrame 同单位。stamp 为采样结束的毫秒时间戳，0 代表没有时间戳。
struct Pulse {
    var beat = 0.0, bpm = 93.0, low = 0.0, mid = 0.0, high = 0.0, level = 0.0, energy = 0.0, stamp = 0.0
    var bars = [Double](repeating: 0, count: 24)
    var live = false
    var recentLevels: [Double]?

    mutating func update(_ input: Pulse, dt: Double, quiet: Double, delay: Double) {
        live = quiet < 0.5 - 1e-9
        let gain = live ? max(0, 1 - quiet * 4) : 0
        let rise = 1 - exp(-dt / 0.012), fall = 1 - exp(-dt / (live ? 0.105 : 0.18))
        func smooth(_ a: Double, _ b: Double) -> Double {
            let target = b * gain
            return a + (target - a) * (target > a ? rise : fall)
        }
        low = smooth(low,input.low)
        mid = smooth(mid,input.mid)
        high = smooth(high,input.high)
        level = smooth(level,input.level)
        energy = smooth(energy,input.energy)
        for i in bars.indices { bars[i] = smooth(bars[i],input.bars[i]) }
        let lock = live && (40...240).contains(input.bpm) && input.beat.isFinite
        let first = beat == 0
        bpm += ((lock ? input.bpm : 93) - bpm) * (first ? 1 : 1 - exp(-dt * (live ? 8 : 3)))
        beat += dt * bpm / 60
        if lock {
            let offset = input.beat + delay * input.bpm / 60 - beat
            let error = offset - floor(offset + 0.5)
            if first { beat = max(0, beat + error) }
            else { beat += min(dt, max(-0.58 * dt, error * (1 - exp(-10 * dt)))) }
        }
    }
}

struct Eye {
    var sight = Vec(1,0,0), aperture = Four.zero, fold = Four.zero
    var lift: Float = 0, press: Float = 0, wide: Float = 0, shut: Float = 0, recess: Float = 0
}

final class Motion: Performer {
    private let flow: ActFlow
    var profile: ActorProfile { player.profile }
    var visibleSlots: UInt8 {
        get { flow.visibleSlots }
        set { flow.visibleSlots = newValue & 0x3f }
    }
    private let player: ActPlayer
    private(set) var pulse = Pulse()
    private var source: Pulse?, pending: Pulse?, silence = Double.infinity, latency = 0.0
    private var playingOverride: Bool?
    private var previousPlaying = false
    var halfWidth: Float = 8
    func place(half: Float, browse: Float, park: Float) {
        halfWidth = half
        flow.place(half:half,browse:browse,park:park)
    }
    var car: CarPose { flow.car }
    var settled: Bool { flow.settled }
    var body: Matrix { flow.body }
    var flap: Float { flow.flap }
    var grip: Float { flow.grip }
    var joints: [String:Matrix] { player.joints }
    var weights: [String:Float] { player.weights }
    var eyes: [Eye] { player.face.eyes }
    var drift: Four { player.face.drift }
    var lift: Four { player.face.lift }
    var lip: Four { player.face.lip }
    var grin: Four { player.face.grin }
    var action: String { player.action }
    var posture: String { player.posture }
    var dizzyTime: Float? { flow.dizzy.time }
    var dizzyRelease: Float { flow.dizzy.release }
    var watchingCursor: Bool { player.face.kind == "cursor" }
    var seated: Bool { flow.part == .park && flow.ride == ActRig.land }
    var seatedTime: Float { flow.seated }
    var shakeLevel: Float {
        get { flow.dizzy.level }
        set { flow.dizzy.level = newValue }
    }
    func startDizzy() {
        guard seated, dizzyTime == nil else { return }
        flow.dizzy.begin()
    }
    func interruptDizzy() { flow.dizzy.interrupt() }
    var fireworkTime: Float? { flow.firework.time }
    var fireworkPlan: ActFirework.Plan { flow.firework.plan }
    var fireworkLeaving: Bool { flow.firework.leaving != nil }
    var props: ActProps? { player.props }
    var standing: Bool { flow.part == .browse && flow.settled && flow.ride == 0 }
    func startFirework(_ plan: ActFirework.Plan) {
        guard fireworkTime == nil, dizzyTime == nil, plan.seat ? seated : standing else { return }
        flow.dizzy.level = 0
        flow.firework.begin(plan)
    }
    func interruptFirework() { flow.firework.interrupt() }

    init(profile: ActorProfile = .raccoon, seed: UInt64 = .random(in: .min ... .max)) {
        flow = ActFlow(profile:profile)
        player = ActPlayer(seed:seed,profile:profile)
    }
    convenience init(directory: URL, profile: ActorProfile = .raccoon, seed: UInt64 = .random(in: .min ... .max)) throws {
        self.init(profile:profile,seed:seed)
    }

    func cue(_ cue: Cue) {
        switch cue {
        case .pause: playingOverride = false
        case .resume, .firstBeat: playingOverride = true
        case .nextSong: player.listening.nextSong()
        case .choose, .waitLoading, .enter: playingOverride = nil
        default: break
        }
        flow.cue(cue,half:halfWidth)
    }

    // 在绘制队列投递。两帧之间的短鼓点取峰值，静音包不让信号续期。
    func receive(_ frame: Pulse) {
        let delay = frame.stamp == 0 ? 0 : Date().timeIntervalSince1970 - frame.stamp / 1000
        guard abs(delay) <= 0.5, frame.bars.count == 24 else { return }
        func unit(_ x: Double) -> Double { x.isFinite ? min(1,max(0,x)) : 0 }
        var v = frame
        v.low = unit(v.low); v.mid = unit(v.mid); v.high = unit(v.high)
        v.level = unit(v.level); v.energy = unit(v.energy); v.bars = v.bars.map(unit)
        if v.live && v.level > 0 { silence = 0; latency = max(0,delay) }
        else if let old = source { v.beat = old.beat; v.bpm = old.bpm }
        if !v.live { silence = .infinity; pending = nil }
        source = v
        if let a = pending {
            v.level = max(a.level,v.level); v.energy = max(a.energy,v.energy)
            v.low = max(a.low,v.low); v.mid = max(a.mid,v.mid); v.high = max(a.high,v.high)
            for i in v.bars.indices { v.bars[i] = max(a.bars[i],v.bars[i]) }
        }
        pending = v
    }

    // 真节拍可直接放入帧输入，也可在音频回调间累计峰值。断流只留呼吸。
    func update(_ dt: Double, _ input: PerformanceInput) {
        guard dt.isFinite, dt >= 0 else { return }
        if previousPlaying != input.playing { playingOverride = nil }
        previousPlaying = input.playing
        let playing = playingOverride ?? input.playing
        if input.pulse.live { receive(input.pulse) }
        var left = min(0.25,dt)
        repeat {
            let h = min(left,1.0/30.0)
            let raw = pending ?? source
            pending = nil
            if playing, let raw, silence < 0.5 {
                pulse.update(raw,dt:h,quiet:silence,delay:latency+silence)
            } else {
                pulse.live = false
                let k = exp(-h*13)
                pulse.level *= k
                pulse.energy *= k
                pulse.low *= k
                pulse.mid *= k
                pulse.high *= k
                for i in pulse.bars.indices { pulse.bars[i] *= k }
            }
            silence += h
            let step = flow.advance(Float(h),half:halfWidth,playing:playing,low:Float(pulse.low),tape:input.tapeInHand)
            player.pose(Float(h),flow,step,pulse,playing,input)
            left -= h
        } while left > 1e-9
    }
}
