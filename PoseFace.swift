// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import simd

struct FaceInput {
    var dt: Float = 0, time: Float = 0, beat: Float = 0, energy: Float = 0
    var ride: Float = 0, sit: Float = 0, move: Float = 0, reaction: Float = .infinity, angle: Float = 0
    var group = Vec.zero, mode: StageMode = .hidden
    var playing = false, waiting = false, night = false, dismount = false
    var pointer: SIMD2<Float>?, target: Vec?
    var look: (kind: String, yaw: Float, pitch: Float)?
    var face = [String: Float](), pulse = Pulse()
    var viewer = Vec(13,7.9,44), choices = [(slot:Int,point:Vec)](), slot = -1
}

// 表情先影响转头和肩膀。等头部关节落定，再把视线转进头部坐标。
final class ActFace {
    private enum Phase { case idle, leave, insert, jump, sit, walk, wait, select }
    private var phase: Phase = .idle
    private var random: ActRandom
    private var elapsed: Float = 0, paused: Float = 0, dwell: Float = 0, lean: Float = 0, wander: Float = 0
    private var count = 0, choice = 0, lastSlot = -1
    private(set) var kind = ""
    private(set) var tracking: Float = 0
    private var fixing: Float = 0, jitter: Float = 0, dt: Float = 0
    private var point = Vec.zero, previous: Vec?, flow = Vec.zero
    private var iris = SIMD2<Float>.zero, start = SIMD2<Float>.zero, tremor = SIMD2<Float>.zero
    private var gaze = (turn: Float(0), tilt: Float(0), yaw: Float(-0.55), pitch: Float(0), dip: Float(0))
    private var blink: Float, slow: Float = 1, doubleBlink = false, leftFirst = true
    private var smooth = [String: Float](), values = [String: Float]()
    private(set) var eyes = [Eye(), Eye()]
    private(set) var drift = Four.zero, lift = Four.zero, lip = Four.zero, grin = Four.zero

    init(seed: UInt64) {
        var rng = ActRandom(seed: seed)
        blink = actMix(1.65,3.2,rng.unit())
        random = rng
    }

    private func settle(_ speed: Float) -> Float { 1 - exp(-dt * speed) }

    private func advance(_ f: FaceInput) {
        let stage: Phase
        if f.mode == .leaving { stage = .leave }
        else if f.mode == .inserting && !f.waiting { stage = .insert }
        else if f.ride > 0 && (f.sit < 1 || f.dismount) { stage = .jump }
        else if f.sit == 1 { stage = .sit }
        else if f.move > 0.01 { stage = .walk }
        else if f.waiting { stage = .wait }
        else { stage = f.mode == .select ? .select : .idle }
        if stage != phase {
            phase = stage
            elapsed = 0
            dwell = 0
            count = 0
        }
        elapsed += dt
        paused = !f.playing && phase == .sit ? paused + dt : 0
        dwell -= dt
        if dwell <= 0 {
            count += 1
            lean = (random.unit() < 0.5 ? 1 : -1) * actMix(0.55,1,random.unit())
            wander = actMix(-0.28,0.41,random.unit())
            let n = f.choices.count
            if n > 0 {
                choice = count == 1 ? min(1,n-1) : (choice + 1 + Int(random.unit() * Float(n-1))) % n
            }
            dwell = actMix(1.09,2.86,random.unit())
            if phase == .walk { dwell = count == 1 ? actMix(0.74,1.01,random.unit()) : count == 2 ? 0.56 : 3 }
            if phase == .select && count == 1 { dwell = 0.82 }
        }
        jitter -= dt
        if jitter <= 0 {
            jitter = actMix(0.21,0.61,random.unit())
            tremor = SIMD2(actMix(-0.017,0.017,random.unit()),actMix(-0.011,0.011,random.unit()))
        }
    }

    // 先看正拿着的东西，再看用户。升带时沿同一条轨迹追踪，不重复起转。
    private func focus(_ f: FaceInput, _ clicked: Bool) -> (String, Vec?, Int) {
        if let target = f.target {
            if phase == .insert { return ("deck",target,-1) }
            if phase == .wait { return ("wait",target,-1) }
            if f.face["fly", default: 0] > 0 { return ("tape",target,-2) }
            if f.slot >= 0 || target.y > 2.8 { return ("tape",target,f.slot) }
            return ("paw",target,-1)
        }
        let viewer = ("viewer", Optional(f.viewer), -1)
        if clicked || f.face["bye", default: 0] > 0 || (phase == .leave && elapsed < 0.5) { return viewer }
        if phase == .jump { return ("seat",nil,-1) }
        if f.pointer != nil { return ("cursor",nil,-1) }
        switch phase {
        case .walk where count == 2: return viewer
        case .select:
            let peek = f.face["peek", default: 0] > 0.23 && elapsed > 0.59
            let busy = max(f.face["hurry", default: 0],f.face["scratch", default: 0],f.face["yawn", default: 0])
            if !f.choices.isEmpty && busy < 0.13 && (peek || (count > 2 && count % 3 != 1)) {
                let index = choice % f.choices.count
                return ("tape",f.choices[index].point,f.choices[index].slot)
            }
            return viewer
        case .sit:
            if f.face["next", default: 0] > 0.06 || (paused > 0 && paused < 1.26) { return viewer }
            let name = f.look?.kind ?? (count == 1 || wander < -0.1 ? "viewer" : "relax")
            return name == "viewer" ? viewer : (name,nil,-1)
        case .wait: return count % 3 == 2 || f.face["listen", default: 0] > 0.22 ? viewer : ("wait",nil,-1)
        default: return f.mode == .entering && f.move == 0 ? viewer : ("forward",nil,-1)
        }
    }

    func watch(_ f: FaceInput, _ profile: ActorProfile = .raccoon) -> (turn: Float, tilt: Float, yaw: Float, pitch: Float, dip: Float) {
        dt = f.dt
        drift.w = f.time
        advance(f)
        let clicked = f.reaction < (f.sit > 0 ? 0.42 : 0.86)
        let (name,target,slot) = focus(f,clicked)
        if kind != name || lastSlot != slot {
            kind = name
            lastSlot = slot
            fixing = 0
            start = iris
        }
        fixing += dt
        let cursor = kind == "cursor", direct = kind == "viewer" || cursor
        let handling = kind == "deck" || kind == "paw" || kind == "wait"
        let catching = f.face["catching", default: 0], press = f.face["press", default: 0]
        var yaw: Float = -0.53 + wander * 0.23, pitch: Float = -0.037, offset: Float = 0
        if cursor, let xy = f.pointer {
            // 眼高处对视。沿同一个圆缓缓收住转幅，站着向左少转一点。
            let dx = xy.x - f.group.x, dy = xy.y - actMix(profile.sightHeight.x,profile.sightHeight.y,f.sit)
            let x = dx / sqrt(1.69 + dx*dx + dy*dy)
            let y = dy / sqrt(1.44 + dy*dy + 0.38*dx*dx / (1 + 0.19*dx*dx))
            let center = f.angle - atan2(f.viewer.z-f.group.z,f.viewer.x-f.group.x)
            let turn = x * actMix(0.67 + 0.28*x,0.86,f.sit)
            yaw = center + turn + 0.22*x
            offset = -0.22*x
            pitch = 0.555*y - 0.052
        } else if let target {
            var d = actRot(0,f.angle,0).act(target - f.group)
            d.y -= actMix(profile.sightHeight.x,profile.sightHeight.y,f.sit)
            yaw = -atan2(d.z,d.x)
            pitch = atan2(d.y,hypot(d.x,d.z))
            if kind == "tape" {
                // 远端几盘在纵深上挤在一起，把视线落点横向拉开。
                let row = simd_clamp(-0.96 + 0.085 * (target.x - 0.25),-1.45,-0.49)
                let near = simd_clamp(yaw * 0.61 - 0.44 - max(0,7 - d.x) * 0.049,-1.54,-0.43)
                yaw = actMix(near,row,0.65 * actRamp(2.88,3.92,target.y))
                pitch = simd_clamp(0.66 * pitch,-0.27,0.259)
            } else if handling {
                let reach = max(catching,press)
                let aim = -atan2(d.z,max(0.28,d.x,-0.6 * d.x))
                yaw = min(-0.47 + f.angle - 0.11 * reach,aim - 0.18)
                offset = -0.105 * reach
                pitch = simd_clamp(0.74 * pitch - 0.087 * reach,-0.32,0.24)
            } else { pitch = simd_clamp(pitch - 0.191,-0.32,0.29) }
        } else if kind == "seat" {
            yaw = f.dismount ? 0.18 : simd_clamp(0.56 * f.angle - 0.29,-0.52,0.59)
            pitch = f.dismount ? -0.19 : 0.038 + 0.1 * actRamp(0.71,1,f.ride) - 0.37 * actRamp(1.07,1.5,f.ride)
        } else if phase == .sit {
            yaw = f.look?.yaw ?? (wander + 0.13)
            pitch = f.look?.pitch ?? (0.094 * lean - (f.night ? 0.07 : 0))
        } else if kind == "wait" {
            yaw = -0.61
            pitch = -0.23
        }
        if !cursor { yaw = simd_clamp(yaw,-1.56,1.02) }
        point = actRot(0,yaw - f.angle,profile.chin + (cursor ? pitch : simd_clamp(pitch,-0.32,0.29))).act(Vec(1,0,0))
        let surprise = express(f)
        if fixing >= (clicked || handling ? 0.044 : 0.074) {
            let listen = f.face["listen", default: 0], scratch = f.face["scratch", default: 0]
            let yawn = f.face["yawn", default: 0], idle = f.face["idle", default: 0]
            let tilt = cursor ? 0 : direct ? 0.186 * lean * (1 - 0.52 * f.sit) : 0.042 * lean
            let roll = tilt * (1 - max(listen,scratch,yawn)) - 0.215 * scratch + 0.296 * listen
                - 0.12 * f.face["peek", default: 0] - 0.09 * surprise + yawn * (0.13 - 0.17 * actRamp(0.9,2.38,idle))
            let chin = cursor ? 0.64 * pitch + 0.04 * yawn :
                simd_clamp(pitch * (pitch < 0 ? 0.49 : 0.75),-0.078,0.211)
                + 0.091 * surprise + 0.146 * yawn + 0.04 * f.face["hurry", default: 0] + 0.024 * listen
            let look = cursor ? yaw + offset : simd_clamp(yaw + offset,-1.45 + 0.6 * f.sit,0.84)
            let rate = settle(clicked || handling ? 20 : direct ? 14 : 12)
            gaze.yaw += simd_clamp((look - gaze.yaw) * rate,-5.35 * dt,5.35 * dt)
            gaze.pitch = actMix(gaze.pitch,chin,rate)
            gaze.tilt = actMix(gaze.tilt,roll,settle(8))
            if cursor || tracking > 0 {
                tracking = actMix(tracking,cursor ? 1 : 0,rate)
                if tracking < 0.0001 { tracking = 0 }
            }
        }
        if fixing >= 0.154 {
            let turn = f.sit > 0 ? yaw * 0.18 : (yaw + 0.47) * 0.107
            let limit = 0.084 + 0.065 * f.sit
            gaze.turn = actMix(gaze.turn,simd_clamp(turn,-limit,limit),settle(7))
        }
        gaze.dip = max(0.48 * actPeak(paused,0.057,0.21,0.27,0.49),0.31 * press,
                       0.22 * catching,0.56 * f.face["bye", default: 0])
        return gaze
    }

    private func change(_ name: String, _ target: Float, _ speed: Float) -> Float {
        let x = actMix(smooth[name, default: 0],actUnit(target),settle(speed))
        let value: Float = x < 0.0001 ? 0 : x
        smooth[name] = value
        return value
    }

    // 一只眼略早落下。中途被叫醒时，眼皮沿上一次的位置打开。
    private func lids(_ f: FaceInput, _ sparkle: Float, _ soft: Bool, _ hold: Bool) -> Float {
        let shut = max(f.face["closed", default: 0],actRamp(0.42,0.84,f.face["yawn", default: 0]))
        let want = kind == "cursor" || f.reaction < 0.67 ? 0 : shut * (1 - sparkle)
        let lid = change("closed",want,want > 0.1 ? 27 : 40)
        blink -= dt / slow
        if blink < -0.206 {
            leftFirst = random.unit() < 0.5
            blink = doubleBlink ? actMix(0.055,0.134,random.unit()) : actMix(2.15,5.36,random.unit())
            doubleBlink = blink > 1 && random.unit() < 0.17
            slow = soft && !doubleBlink && random.unit() < 0.46 ? 1.59 : 1
        }
        if sparkle > 0.49 || lid > 0.28 || ((sparkle > 0.18 || hold) && blink >= 0) { blink = max(blink,0.34) }
        func close(_ name: String, _ first: Bool, _ wink: Float) -> Float {
            let fall = actPeak(-blink - (first ? 0 : 0.013),0,0.051,0.084,0.186)
            // 低功耗下每秒只有二十帧，睁眼也要留一帧半开。
            let x = max(lid,fall,wink,values[name, default: 0] - min(0.64,dt * 20))
            values[name] = x
            return x
        }
        let left = close("blink_L",leftFirst,actPeak(f.reaction,0.331,0.421,0.485,0.609))
        let right = close("blink_R",!leftFirst,0)
        return 1 - max(left,right)
    }

    private func express(_ f: FaceInput) -> Float {
        func cue(_ name: String) -> Float { f.face[name, default: 0] }
        let peek = cue("peek"), hurry = cue("hurry"), listen = cue("listen"), scratch = cue("scratch")
        let yawn = cue("yawn"), first = cue("first"), next = cue("next"), tap = cue("tap")
        let catching = cue("catching"), press = cue("press"), bye = cue("bye")
        let clicked = actPeak(f.reaction,0,0.066,0.154,0.35)
        let glad = actPeak(f.reaction,0.16,0.38,0.67,0.94)
        let choose: Float = phase == .insert ? actPeak(elapsed,0,0.09,0.21,0.47) : 0
        let curious: Float = kind == "cursor" ? 1 : kind == "tape" ? 0.64 : 0
        let surprise = max(clicked,choose,first,0.78 * next,0.43 * curious * actRamp(0.46,0.13,fixing),
                           0.52 * actPeak(paused,0,0.11,0.19,0.44))
        let sparkle = max(surprise,cue("wide"))
        let soft = f.night && (f.sit > 0 || phase == .select || phase == .wait)
        let loud: Float = f.playing && f.sit > 0 && f.pulse.live ? actRamp(0.45,0.84,Float(f.pulse.energy)) : 0
        let hit = loud * (0.29 + 0.47 * Float(f.pulse.low))
        let puzzle = max(scratch,listen,0.52 * tap,phase == .wait ? 0.35 : 0)
        let pride = max(glad,0.75 * cue("pat"),0.67 * catching,press,bye)
        let bright = max(pride,cue("open"),hit,curious,next)
        let hold = max(glad,bye,catching,press,cue("fly"),cue("open")) > 0
        let room = lids(f,sparkle,soft,hold)
        // 追鼠标时别把眼睛眯到底，给随瞳孔下移的上眼皮留空间。
        let wide = change("wide",max(sparkle,0.19 * tracking),29)
        let narrow = max(soft ? 0.18 : 0.066,0.51 * peek,0.53 * hurry,0.34 * scratch,
                         0.26 * pride,0.43 * press,0.35 * tap,hit,cue("squint"))
        let squeeze = 1 - 0.62 * tracking
        let pinch = change("squint",narrow * squeeze,17)
        values["wide"] = room * wide
        values["squint"] = room * (1 - wide) * pinch
        values["squint_R"] = room * (1 - wide) * (1 - pinch) * max(0.45 * listen,0.32 * scratch,0.36 * peek) * squeeze

        // 眉先起，嘴角随后。咬下饼干的时刻跟手，不再额外延迟。
        @discardableResult
        func set(_ name: String, _ amount: Float, _ speed: Float, _ gain: Float = 1) -> Float {
            let k = change(name,max(cue(name),amount),speed) * max(0,gain)
            values[name] = k
            return k
        }
        let brow = set("brow_up",max(0.87 * sparkle,0.28 * bright,0.4 * yawn),25)
        let furrow = set("brow_down",max(0.67 * hurry,0.51 * peek,0.42 * press,0.35 * hit,0.21 * puzzle),16,1 - brow)
        set("brow_L_up",max(0.89 * puzzle,0.71 * curious,0.62 * press),18,1 - brow - furrow)
        set("brow_R_up",max(0.78 * glad,0.6 * hurry,0.47 * catching),15,1 - brow - furrow)
        let frown = set("frown",max(0.72 * puzzle,hurry,0.4 * yawn),12,1 - wide)
        let smile = set("smile",max(0.15 + 0.16 * f.sit,0.57 * bright,0.82 * loud,0.66 * glad),
                        10,(1 - frown) * (1 - 0.82 * wide) * (1 - yawn))
        set("smirk",max(pride,0.34 * curious,0.4 * hurry),13,1 - smile - frown)
        set("cheek_up",max(0.82 * smile,0.51 * hit,0.43 * peek,0.55 * yawn),11)
        set("nose_wrinkle",max(0.73 * peek,0.56 * scratch,0.48 * pride,0.64 * hurry,0.57 * yawn),17)
        set("ear_L",max(first,next,0.73 * listen,0.42 * curious,clicked),24)
        set("ear_R",max(0.53 * first,0.44 * choose,0.78 * scratch,0.5 * hit,bye),13)
        let jaw = change("jaw",max(0.76 * surprise,yawn,0.2 * hit,0.23 * glad),18)
        values["mouth_open"] = max(jaw,actUnit(cue("mouth_open")))
        return surprise
    }

    // 虹膜跟视线走，角膜只沿着眼窝后缩。眼皮与投影共用同一条弧。
    private func eye(_ side: Float, _ shut: Float, _ squint: Float, _ brow: Float, _ iris: SIMD2<Float>) -> Eye {
        let wide = values["wide", default: 0], pinch = squint * (1 - wide)
        let press = values["brow_down", default: 0], open = 1 - shut
        let cheek = actUnit(values["cheek_up", default: 0] + 0.38 * values["smile", default: 0]
                            + 0.19 * values["nose_wrinkle", default: 0])
        let yaw = iris.x + 0.044 * side, pitch = iris.y
        let width = 0.134 + 0.006 * wide - 0.006 * pinch - 0.004 * shut
        let rise = 0.076 + 0.049 * wide - 0.047 * pinch - 0.011 * press + 0.006 * brow + 0.052 * pitch
        let top = open * simd_clamp(rise,0.018,0.13)
        let bottom = open * (0.104 + 0.019 * wide - 0.057 * pinch - 0.026 * cheek - 0.033 * pitch)
        let tilt = -0.002 + 0.007 * cheek, arch = (-0.023 + 0.035 * cheek + 0.014 * pinch) * shut
        let slope = open * (0.029 * press - 0.014 * brow - 0.006) * (1 - 0.6 * pinch)
        return Eye(sight: Vec(cos(pitch) * cos(yaw),sin(pitch),-cos(pitch) * sin(yaw)),
                   aperture: Four(width,top,bottom,min(1,open * 3)), fold: Four(side,tilt,arch,slope),
                   lift: brow, press: press, wide: wide, shut: shut, recess: 0.011 * shut + 0.004 * pinch)
    }

    func apply(head: Matrix, profile: ActorProfile, joints: inout [String:Matrix], weights: inout [String:Float], dizzy: ActDizzy = ActDizzy(),
               act: FireworkPose? = nil) {
        // 扣掉转头、歪头和点头的角度，使眼珠继续看同一个目标。
        let d = head.transpose * Four(point,0)
        let yaw = -atan2(d.z,max(0.16,d.x)), pitch = atan2(d.y,hypot(d.x,d.z))
        let shake = kind == "cursor" ? .zero : tremor
        let aim = SIMD2(simd_clamp(0.9 * yaw + shake.x,-0.24,0.24),simd_clamp(0.78 * pitch + shake.y,-0.205,0.17))
        // 从一端扫到另一端仍比头快，但不能在一帧内横穿眼白。
        let delta = start + (aim - start) * actRamp(0,0.036,fixing) - iris
        let step = min(0.28,10.5 * dt)
        iris += delta * min(1,step / max(0.00001,simd_length(delta)))
        let mix = dizzy.weight, t = dizzy.time ?? 0
        var spin = dizzy.warning*0.75
        if mix > 0 {
            let swirl = actRamp(1.53,1.18,t)+actPeak(t,2.19,2.36,2.62,2.85)
            let miss = actPeak(t,1.13,1.38,1.99,2.16)
            let blink = max(actPeak(t,2.08,2.17,2.23,2.32),actPeak(t,2.38,2.44,2.49,2.54),
                            actPeak(t,2.57,2.64,2.67,2.73),actPeak(t,2.76,2.84,3.04,3.16))
            let proud = actPeak(t,4.51,5.04,5.79,5.98)
            spin = actMix(spin,swirl,mix)
            func set(_ key: String, _ x: Float) { values[key] = actMix(values[key] ?? 0,x,mix) }
            set("blink_L",blink)
            set("blink_R",max(blink,0.41*swirl))
            set("wide",max(0.62*swirl,miss))
            set("squint",max(0.17*proud,0.41*actPeak(t,3.22,3.4,3.66,3.92)))
            set("squint_R",0.33*proud)
            set("brow_down",0)
            set("brow_up",miss)
            set("brow_L_up",swirl)
            set("brow_R_up",proud)
            set("mouth_open",0.19*swirl+0.92*miss)
            set("frown",0.22*actPeak(t,2.17,2.41,3.52,3.97))
            set("smile",0.4*proud)
            set("smirk",0.71*swirl+0.42*proud)
            set("cheek_up",0.62*proud)
        }
        if let act, act.look > 0 {
            for key in ["blink_L","blink_R","wide","squint","squint_R","brow_up","brow_down","brow_L_up","brow_R_up",
                        "mouth_open","frown","smile","smirk","cheek_up","nose_wrinkle","ear_L","ear_R"] {
                values[key] = actMix(values[key] ?? 0,act.face[key] ?? 0,act.look)
            }
        }
        if dizzy.recovery < 0.5 {
            let blink = actPeak(dizzy.recovery,0,0.085,0.25,0.37)
            for k in ["blink_L","blink_R"] { values[k] = max(blink,values[k] ?? 0) }
        }
        let angle = dizzy.time == nil ? drift.w*13 : t*14
        var target = iris
        if mix > 0 {
            let down = actPeak(t,3.21,3.56,4.3,4.61)+actPeak(t,5.09,5.21,5.37,5.54)
            let look = actPeak(t,5.38,5.57,5.78,5.96)
            let upward = actPeak(t,4.37,4.64,4.91,5.13)
            target = iris+(SIMD2(0.035*look-0.14*upward,0.14*upward-0.157*down-0.07*look)-iris)*mix
        }
        if let act { target += (act.iris-target)*act.look }
        for (name,value) in values where name != "squint_R" { weights[name] = value }
        let smile = values["smile", default: 0], cheek = values["cheek_up", default: 0]
        for (i,k) in ActRig.sides.enumerated() {
            let s: Float = i == 0 ? 1 : -1
            let smirk = i == 0 ? values["smirk", default: 0] : 0
            let grinSide = actUnit(smile + smirk)
            let squint = actUnit(values["squint", default: 0] + (i == 0 ? 0 : values["squint_R", default: 0]))
            let brow = actUnit(values["brow_up", default: 0] + values["brow_" + k + "_up", default: 0])
            var gaze = target
            if spin > 0 {
                let phase = angle*s+(i == 0 ? 0 : 2.25)
                gaze += (SIMD2(0.235*cos(phase),0.183*sin(phase))-gaze)*spin
            }
            let turn = Matrix(actRot(0,gaze.x,gaze.y))
            let e = eye(s,values["blink_" + k, default: 0],squint,brow,gaze)
            eyes[i] = e
            let socket = head * Matrix.move(profile.socket.x,profile.socket.y,profile.socket.z * s)
            joints[profile.eyeNode + k] = socket * turn
            joints[profile.lidNode + k] = socket
            joints[profile.corneaNode + k] = socket * Matrix.move(-e.recess,0,0)
            grin[i] = grinSide + 0.27 * smirk
            grin[i+2] = values["frown", default: 0]
            lift[i] = actUnit(cheek + 0.38 * grinSide + 0.14 * squint)
            lift[i+2] = values["ear_" + k, default: 0]
            weights["smile_" + k] = grinSide - smile
            weights["cheek_" + k + "_up"] = lift[i] - cheek
        }
        lip = Four(values["mouth_open", default: 0],0,0,max(grin.x,grin.y))

        // 用脸颊的位移带动毛尖，急停或落座时限制最大偏移。
        let sample = actPoint(head,profile.cheek)
        if let previous, dt > 0 {
            let lag = (previous - sample) * (0.074 / dt)
            let limit = 0.41 / max(0.41,simd_length(lag))
            flow = actMix(flow,lag * limit,settle(17))
        }
        previous = sample
        drift = Four(flow,drift.w)
    }
}
