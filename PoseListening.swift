// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import simd

struct SeatPose {
    var pose = "并脚", action = ""
    var u: Float = 0, gain: Float = 0, ready: Float = 0, motion: Float = 0, variation: Float = 1
    var curl: Float = 0, rear: Float = 0, turn: Float = 0, pair: Float = 0
    var knee: Float = 0, forward: Float = 0, long: Float = 0
    var lean: Float = 0, roll: Float = 0, twist: Float = 0, shift: Float = 0, pivot: Float = 0
    var chin: Float = 0, rock: Float = 1, tilt: Float = 0, nodScale: Float = 1
    var tail: Float = 0, bag: Float = 0, drum: Float = 0, stretch: Float = 0, smack: Float = 0
    var point: Float = 0, kick: Float = 0, flick: Float = 0, listen: Float = 0, brim: Float = 0
    var twistHat: Float = 0, reachBag: Float = 0, bite: Float = 0, treat: Float = 0, nap: Float = 0, wave: Float = 0
    var look: (kind: String, yaw: Float, pitch: Float)?
    var face = [String:Float]()
    private static let rest: [String:Float] = [
        "grip_L":0, "grip_R":0, "pinch_L":0, "pinch_R":0, "snap_L":0, "snap_R":0,
        "spread_L":0, "spread_R":0, "point_L":0, "point_R":0, "pinchWidth_L":ActTransfer.rackScale, "pinchWidth_R":ActTransfer.rackScale
    ]
    var fingers = SeatPose.rest
}

final class Listening {
    // 每个动作只挑适合它的支点。抱尾时用双爪带着身体往右转。
    private typealias Gesture = (name: String, seconds: Float, seats: [Int], drive: Float)
    private static let gestures: [Gesture] = [
        ("抱尾巴",4.9,[0,2],0.25), ("转帽檐",2.85,[0,4,2],0.55), ("掏零食",5.1,[0,2],0.38),
        ("打鼓",4.15,[1,2,0],0.87), ("陶醉",4.3,[3,4,0],0.32), ("看用户",2.9,[2,3,1],0.5),
        ("踢腿",3.65,[3,0,4],0.9), ("甩尾巴",3.1,[2,1,4],0.65), ("伸懒腰",4.15,[0,4],0.29),
        ("打盹",5.6,[1,2],0.05), ("指喇叭",3.3,[0,4],0.76), ("拍车",3.4,[3],0.71),
        ("扶耳",3.5,[0,1,3],0.45), ("响指",3.25,[0,2,4],0.82)
    ]
    // 胸的前倾、侧倾、转向；胯的侧移、朝向和下巴的仰角。
    private static let seats: [(name: String, chest: Vec, base: Vec)] = [
        ("并脚",     Vec(0.024,0.093,-0.061),   Vec(-0.021,-0.012,0)),
        ("探身",     Vec(-0.231,0.074,-0.103),  Vec(0.036,-0.042,-0.07)),
        ("屈膝",     Vec(-0.085,-0.135,-0.077), Vec(-0.052,0.053,0.025)),
        ("撑垫后仰", Vec(0.218,0.354,-0.063),   Vec(0.052,-0.028,0.091)),
        ("偏腿侧坐", Vec(0.038,-0.197,0.249),   Vec(-0.07,-0.092,0.026)),
        ("抱尾",     Vec(-0.177,-0.123,0.33),   Vec(0.027,0.067,-0.038)),
        ("伸腿",     Vec(0.131,0.034,-0.06),    Vec(0.013,0.014,0.056))
    ]
    private var random: ActRandom
    private var pool = [Gesture](), recent = [String](), tracks = 0
    private var last = 0, from = 0, to = 0, event = ""
    private var clock: Float = 0, age: Float = 0, span: Float = 0, start: Float = 0, duration: Float = 1
    private var live: Float = 0, smooth: Float = 0, flow: Float = 0, released: Float = 1
    private var waiting: Float = 0, variation: Float = 1, change = Float.infinity

    init(seed: UInt64) { random = ActRandom(seed: seed) }

    func nextSong() {
        change = 0
        tracks += 1
    }

    private func range(_ a: Float, _ b: Float) -> Float { actMix(a,b,random.unit()) }

    private func begin(_ night: Bool) {
        if pool.isEmpty { pool = Self.gestures }
        // 一轮抽完再洗，跨轮避开刚做过的四个动作。
        var best: Float = -1, index = 0
        for (i,g) in pool.enumerated() where !recent.contains(g.name) {
            let match = 1 - abs(smooth - g.drive)
            var bias = 0.13 + 2.8 * match * match * match
            if g.name == "打盹" { bias *= night ? 4.5 : clock < 45 ? 0.018 : 0.55 }
            if g.name == "伸懒腰" && recent.first == "打盹" { bias *= 4 }
            if g.name == "掏零食" && tracks > 1 { bias *= 1.55 }
            let score = -bias / log(max(1e-8, min(0.99999994, random.unit())))
            if score > best { best = score; index = i }
        }
        let g = pool.remove(at: index)
        event = g.name
        recent.insert(event, at: 0)
        if recent.count > 4 { recent.removeLast() }
        from = to
        let allowed = g.seats.filter { $0 != from && $0 != last }
        let options = allowed.isEmpty ? g.seats : allowed
        to = options[min(options.count - 1, Int(random.unit() * Float(options.count)))]
        if (event == "陶醉" || event == "踢腿") && from != 6 && random.unit() < 0.63 { to = 6 }
        last = from
        age = 0
        variation = range(0.82,1.16)
        duration = g.seconds * range(0.93,1.11) * (1.05 - 0.11 * smooth)
        start = range(1.12,1.55)
        span = start + duration + range(0.72,3.7) * (1.24 - 0.55 * smooth)
    }

    func update(sit: Float, dt: Float, playing: Bool, dismount: Bool, beat: Float,
                pulse: Pulse, energy: Float, night: Bool, reaction: Float) -> SeatPose {
        var p = SeatPose()
        guard sit > 0 else {
            if clock > 0 || released != 1 {
                last = 0; from = 0; to = 0; event = ""
                clock = 0; age = 0; span = 0; start = 0; waiting = 0
                variation = 1; released = 1
            }
            live = 0; smooth = 0; flow = 0; change = .infinity
            p.motion = energy
            return p
        }
        let seated = sit >= 1 && !dismount
        let sound = playing && pulse.live
        change += dt
        live = actMix(live, sound ? 1 : 0, 1 - exp(-dt * 7))
        let strength = sound ? min(1,max(0,Float(pulse.energy))) : 0
        smooth = actMix(smooth, strength, 1 - exp(-dt * 2.4))
        if dismount || reaction < 0.34 { released = max(0,released - dt * 4.3) }
        else if seated { released = min(1,released + dt * 3) }
        let load = actRamp(0.16,0.8,clock) * sit * actRamp(0,1,released)
        flow = actMix(flow, sound ? energy : 0, 1 - exp(-dt * 9))
        p.motion = actMix(energy,flow,load)
        if seated {
            clock += dt
            // 被点时先收手，放开后不把半途收走的零食再变出来。
            if released == 0 && !event.isEmpty { age = max(age,start + duration); event = "" }
            // 暂停时把手边的事做完，继续播放才抽下一件。
            if playing || (!event.isEmpty && age < start + duration) { age += dt }
            if playing && age >= span && reaction >= 0.34 { begin(night) }
        }
        waiting = playing ? max(0,waiting - 12 * dt) : min(3.2,waiting + dt)
        p.ready = load; p.variation = variation
        let u = min(1,max(0,(age - start) / duration))
        p.u = u
        p.action = u > 0 && u < 1 ? event : ""
        p.gain = p.envelope(0,0.21,0.8,1)
        if p.action == "抱尾巴" { p.curl = p.envelope(0.08,0.31,0.74,0.96) }

        // 先松开支撑手，移胯，再让胸、下巴、小腿跟上。
        let travel = actRamp(0.06,0.94,age), transit = from == to ? 0 : sin(.pi * travel) * load
        let tiny = sin(clock * 1.71 + sin(clock * 0.65)) * load
        let a = Self.seats[from], b = Self.seats[to], hug = Self.seats[5]
        let chest = actMix(actMix(a.chest,b.chest,actRamp(0.135,1.04,age)) * load,hug.chest,p.curl)
        var base = actMix(a.base,b.base,travel)
        base.z = actMix(a.base.z,b.base.z,actRamp(0.25,1.15,age))
        base = actMix(base * load,hug.base,p.curl)
        let legs = actRamp(0.29,1.21,age)
        func leg(_ i: Int) -> Float { actMix(from == i ? 1 : 0,to == i ? 1 : 0,legs) * load * (1 - p.curl) }
        p.turn = leg(4); p.pair = leg(0); p.knee = leg(2); p.forward = leg(1); p.long = leg(6)
        let prop = from == 3 ? actRamp(0,0.63,age) : actRamp(0.31,1.05,age)
        p.rear = actMix(from == 3 ? 1 : 0,to == 3 ? 1 : 0,prop) * load
        let back = actPeak(change,0.04,0.44,0.65,1.15) * load
        let startle = actPeak(change,0,0.11,0.19,0.46) * load
        p.pose = p.curl > 0.55 ? hug.name : b.name
        p.lean = chest.x - 0.058 * transit + 0.043 * startle - 0.082 * back
        p.roll = chest.y + 0.017 * tiny
        p.twist = chest.z
        p.shift = base.x + 0.017 * tiny + (from == 3 || to == 3 ? 0 : 0.028 * transit)
        p.pivot = base.y
        p.chin = base.z + 0.072 * startle
        p.rock = 1 - 0.77 * (p.rear + p.curl)
        p.nodScale = 1 + 0.33 * back
        if startle > 0 || back > 0 {
            p.face = ["wide":startle, "brow_up":startle, "smile":back * 0.69]
        }
        if p.gain > 0 { p.animate(beat: beat, live: live, power: 0.35 + 0.65 * smooth) }
        if night && waiting > 1.24 {
            p.face["closed"] = max(p.face["closed"] ?? 0,0.88 * actRamp(1.24,3.2,waiting) * load)
        }
        if startle > 0.1 {
            p.look = ("viewer",0,0)
            p.face["closed"] = (p.face["closed"] ?? 0) * (1 - startle)
        }
        return p
    }
}

private extension SeatPose {
    func envelope(_ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Float {
        actPeak(u,a,b,c,d) * ready
    }

    mutating func gaze(_ kind: String, _ yaw: Float = 0, _ pitch: Float = 0) {
        if gain > 0.012 { look = (kind,yaw,pitch) }
    }

    // 眼神先行。手碰到实物后再动帽檐、翻包或咬下饼干。
    mutating func animate(beat: Float, live: Float, power: Float) {
        switch action {
        case "抱尾巴":
            gaze(u < 0.38 || u > 0.76 ? "tail" : "viewer",0.42,-0.32)
            tilt = -0.125 * curl
            // 暂停后仰时左肩随爪往尾尖靠，保持双爪贴着毛。
            roll -= 0.09 * (1 - live) * curl
            nodScale -= 0.69 * curl
            face["smile"] = 0.92 * curl
            face["closed"] = envelope(0.32,0.45,0.61,0.71)
            face["cheek_up"] = 0.65 * curl
            fingers["spread_R"] = 0.36 * curl
        case "转帽檐":
            gaze(u < 0.4 ? "hat" : "viewer",-0.18,0.028)
            brim = envelope(0.06,0.327,0.686,0.976)
            twistHat = envelope(0.325,0.51,0.55,0.705) - 0.18 * envelope(0.51,0.645,0.71,0.89)
            chin -= 0.065 * brim
            roll = actMix(roll,0.14,brim)
            tilt = 0.189 * brim
            nodScale -= 0.87 * gain
            rock *= 1 - 0.9 * gain
            fingers["pinch_L"] = envelope(0.25,0.34,0.63,0.72)
            face["smirk"] = envelope(0.34,0.56,0.85,1)
            face["brow_L_up"] = 0.84 * gain
        case "掏零食":
            gaze(u < 0.36 ? "pouch" : u < 0.67 ? "snack" : "viewer",u < 0.36 ? 0.25 : 0.32,u < 0.36 ? -0.28 : -0.062)
            let chew = envelope(0.57,0.625,0.827,0.894) * (0.5 - 0.5 * cos((u - 0.57) * 72))
            reachBag = envelope(0.07,0.235,0.77,0.946)
            bite = envelope(0.28,0.515,0.58,0.761)
            treat = envelope(0.228,0.307,0.531,0.598)
            bag = 0.128 * envelope(0.112,0.224,0.277,0.44)
            roll = actMix(roll,0.055,gain)
            twist = actMix(twist,0.053,gain)
            lean = actMix(lean,-0.111,gain) + 0.073 * bite
            nodScale -= 0.94 * gain
            rock *= 1 - 0.89 * gain
            chin += 0.041 * chew + 0.054 * bite
            face["mouth_open"] = max(envelope(0.415,0.502,0.544,0.603),0.46 * chew)
            face["cheek_up"] = max(chew,0.7 * envelope(0.58,0.73,0.87,1))
            face["closed"] = envelope(0.514,0.578,0.665,0.768)
            face["nose_wrinkle"] = 0.7 * chew
            face["smile"] = envelope(0.59,0.72,0.88,1)
            fingers["pinch_R"] = envelope(0.178,0.242,0.54,0.687)
        case "打鼓":
            gaze(u < 0.38 ? "feet" : "viewer",-0.12,-0.28)
            drum = gain * live
            lean += (0.077 * forward - 0.014) * gain
            roll += 0.047 * gain * sin(beat * 2 * .pi - 0.82) * motion
            nodScale += 0.43 * gain
            face["smirk"] = 0.74 * gain
            face["brow_R_up"] = 0.65 * gain
            fingers["spread_L"] = 0.7 * gain
            fingers["spread_R"] = 0.46 * gain
        case "陶醉":
            let swing = sin(beat * .pi * 0.5 + 0.14) * live * power
            gaze("listen",0.24 * swing,0.076)
            chin += 0.234 * gain
            lean += 0.088 * gain
            tilt = (0.194 * swing - 0.11) * gain
            nodScale -= 0.72 * gain
            face["closed"] = envelope(0.12,0.253,0.78,0.89)
            face["smile"] = 0.97 * gain
            face["cheek_up"] = 0.73 * gain
        case "看用户":
            gaze("viewer")
            tilt = 0.243 * envelope(0.142,0.33,0.54,0.79)
            wave = envelope(0.222,0.44,0.66,0.922)
            lean -= 0.065 * gain
            face["brow_L_up"] = 0.97 * gain
            face["smirk"] = envelope(0.24,0.4,0.84,1)
            fingers["spread_R"] = wave
        case "踢腿":
            gaze(u < 0.36 ? "feet" : "viewer",0.19,-0.281)
            kick = envelope(0.09,0.27,0.79,0.988) * live
            lean += 0.068 * kick
            chin += 0.063 * kick
            face["smile"] = 0.85 * kick
            face["mouth_open"] = 0.4 * kick
        case "甩尾巴":
            gaze(u < 0.68 ? "tail" : "viewer",0.654,-0.234)
            tail = -0.21 * envelope(0.12,0.25,0.27,0.41) + 0.51 * envelope(0.26,0.468,0.49,0.79)
            tail += -0.234 * envelope(0.59,0.766,0.78,0.91) + 0.065 * envelope(0.77,0.88,0.89,1)
            twist += 0.123 * gain
            roll -= 0.083 * gain
            face["brow_R_up"] = gain
            face["smirk"] = 0.81 * gain
        case "伸懒腰":
            gaze("listen",0.08,0.127)
            stretch = envelope(0.142,0.476,0.686,0.977)
            lean += 0.214 * stretch - 0.125 * envelope(0.036,0.15,0.17,0.33)
            roll *= 1 - 0.8 * stretch
            chin += 0.137 * stretch
            tilt = 0.132 * stretch
            nodScale -= 0.9 * gain
            face["closed"] = envelope(0.165,0.38,0.662,0.82)
            face["mouth_open"] = 0.88 * envelope(0.24,0.485,0.611,0.761)
            face["nose_wrinkle"] = stretch
            fingers["spread_R"] = stretch
            fingers["spread_L"] = stretch
        case "打盹":
            gaze(u < 0.678 ? "feet" : "viewer",-0.18,-0.315)
            let pop = envelope(0.678,0.733,0.765,0.894)
            nap = envelope(0.072,0.425,0.7,0.762)
            rock *= 1 - 0.96 * gain
            nodScale -= 0.98 * gain
            chin += -0.201 * nap + 0.115 * pop + 0.069 * envelope(0.353,0.391,0.414,0.467)
            lean += -0.142 * nap + 0.132 * pop
            tilt = 0.228 * nap - 0.103 * pop
            tail = 0.228 * pop
            face["closed"] = max(0.82 * envelope(0,0.18,0.23,0.33),envelope(0.212,0.38,0.668,0.705))
            face["wide"] = max(pop,face["wide"] ?? 0)
            face["brow_up"] = face["wide"]
            face["mouth_open"] = 0.2 * nap + 0.67 * pop
            face["frown"] = 0.42 * envelope(0.77,0.83,0.91,1)
            fingers["spread_L"] = 0.8 * pop
            fingers["spread_R"] = 0.8 * pop
        case "指喇叭":
            gaze(u < 0.61 ? "speaker" : "viewer",-0.733,-0.317)
            point = envelope(0.129,0.404,0.694,0.966)
            roll = actMix(roll,0.291,gain)
            twist = actMix(twist,-0.263,gain)
            lean -= 0.112 * gain
            shift += 0.057 * gain
            face["brow_L_up"] = gain
            face["smile"] = 0.77 * gain
            fingers["point_L"] = point
        case "拍车":
            gaze(u < 0.52 ? "pad" : "viewer",-0.714,-0.33)
            smack = envelope(0.134,0.31,0.696,0.93) * live
            tilt = -0.081 * gain
            face["smirk"] = 0.83 * gain
            fingers["spread_L"] = 0.38 * gain
        case "扶耳":
            gaze("listen",0.022,0.025)
            listen = envelope(0.078,0.346,0.683,0.972)
            tilt = -0.189 * listen
            face["closed"] = envelope(0.35,0.5,0.63,0.73)
            face["smile"] = 0.84 * listen
            fingers["spread_R"] = 0.8 * listen
        case "响指":
            gaze("viewer")
            let f = beat - floor(beat)
            flick = envelope(0.093,0.295,0.733,0.95) * live
            fingers["snap_L"] = flick * actRamp(0.25,0.78,f) * actRamp(1,0.9,f)
            tilt = -0.151 * flick
            face["smirk"] = flick
        default: break
        }
    }
}
