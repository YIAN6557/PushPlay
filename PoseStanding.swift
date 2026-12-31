// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import simd

struct ActStanding {
    private var random: ActRandom, bag = [Int](), last = -1
    private var idle: Float = 0, span: Float = 0, load: Float = 0
    private var thought = Four.zero
    var peek: Float { thought.x }
    var hurry: Float { thought.y }
    var scratch: Float { thought.z }
    var yawn: Float { thought.w }
    var pat: Float = 0, open: Float = 0, fly: Float = 0, tap: Float = 0, listen: Float = 0
    var first: Float = 0, next: Float = 0, drop: Float = 0, knock: Float = 0, toe: Float = 0
    var free: Float = 0, catching: Float = 0, press: Float = 0, squat: Float = 0, brace: Float = 0
    var settle: Float = 0, bye: Float = 0, click: Float = 0, wave: Float = 0
    var hurryBeat: Float { hurry*sin(idle*13.1) }
    var footBeat: Float { toe*(0.5-0.5*cos(load*2.3*2*Float.pi)) }

    init(seed: UInt64) { random = ActRandom(seed:seed) }

    mutating func step(_ dt: Float, _ f: ActFlow, _ night: Bool) {
        var target = Four.zero
        if f.part == .browse && f.settled && f.firework.time == nil {
            idle += dt
            if idle >= span {
                if span == 0 { last = 0 }
                else {
                    if bag.isEmpty { bag = night ? [3,1,2,0,3] : [1,2,0,3] }
                    var i = Int(random.unit()*Float(bag.count))
                    if last == bag[i] { i = (i+1)%bag.count }
                    last = bag.remove(at:i)
                }
                idle = 0
                span = (last == 3 ? 2.86 : (last == 0 ? 1.55 : 1.82))+0.85*random.unit()
            }
            target[last] = actPeak(idle,0,0.37,span-0.57,span-0.13)
        } else { span = 0 }
        thought += (target-thought)*(1-exp(-dt*(span > 0 ? 23 : 7.5)))
        let t = f.trip
        free = actPeak(t,0,0.174,2.75,2.937)
        catching = actPeak(t,1.208,1.645,2.195,2.505)
        press = actPeak(t,1.93,2.255,2.33,2.465)
        squat = actPeak(t,1.883,2.218,2.361,2.585)
        brace = actPeak(t,1.145,1.38,1.448,1.655)
        let start = f.part == .open ? f.elapsed : 99
        let release = exp(-dt*13)
        pat = start == 99 ? pat*release : actPeak(start,0,0.131,0.226,0.338)
        open = start == 99 ? open*release : actPeak(start,0.185,0.448,0.52,0.94)
        fly = start == 99 ? fly*release : actPeak(start,0.48,0.827,1.02,1.47)
        // 肩部可继续缓落，飞带结束后视线和眨眼立即恢复。
        if !f.trackingFlight && fly < 0.0001 { fly = 0 }
        settle = actPeak(f.stopped,0,0.062,0.107,0.343)
        load = f.waiting ? load+dt : 0
        let w = load.truncatingRemainder(dividingBy:4.37)
        let a = (load*2.3).truncatingRemainder(dividingBy:6)
        tap += (actPeak(w,0.09,0.27,0.92,1.19)-tap)*(1-exp(-dt*19))
        knock += (tap*(0.5+0.5*cos(18.4*w))-knock)*(1-exp(-dt*27))
        toe += (actPeak(a,0.3,0.9,3.24,3.94)-toe)*(1-exp(-dt*14))
        listen += (actPeak(w,0.81,1.26,2.57,3.32)-listen)*(1-exp(-dt*14))
        let leave = f.part == .leave && f.ride == 0 ? f.elapsed : 99
        bye = actPeak(leave,0,0.165,0.232,0.413)
        wave = sin(21*leave)
        click = actPeak(f.reaction,0.02,0.16,0.23,0.59)*(1-max(hurry,scratch,yawn))
        first = actPeak(f.music,0,0.075,0.172,0.37)
        next = actPeak(f.next,0,0.115,0.24,0.55)
        drop = actPeak(min(f.music,f.next),0.173,0.311,0.364,0.642)
    }

    func focus(_ a: inout FaceInput, _ f: ActFlow, _ profile: ActorProfile = .raccoon) {
        if a.sit < 1 {
            a.face.merge(["peek":peek,"hurry":hurry,"scratch":scratch,"yawn":yawn,"listen":listen,
                          "pat":pat,"open":open,"fly":f.trackingFlight ? fly : 0,"tap":tap,"bye":bye,"idle":idle,
                          "catching":catching,"press":press]) { _, v in v }
        }
        a.face["first"] = first
        a.face["next"] = next
        if f.part == .choose {
            a.target = press > 0.57 ? Vec(-0.974,0.433,0.86) : f.car.chosenTape.map { actPoint($0) }
        } else if f.mode == .select {
            let u = f.part == .open ? actUnit((f.elapsed-0.54)/0.84) : 1
            for i in ActTransfer.rack.indices where f.visibleSlots & (1 << i) != 0 {
                let p = u == 1 ? ActTransfer.show(i) : actPoint(ActTransfer.flight(i,u))
                a.choices.append((i,p))
            }
            if let hover = f.hover, let item = a.choices.first(where: { $0.slot == hover }) {
                a.slot = hover
                a.target = item.point+Vec(0,0.37,0.507)
            } else if f.trackingFlight && fly > 0 && !a.choices.isEmpty {
                let n = a.choices.count
                let item = a.choices[min(n-1,Int(actRamp(0.74,1.44,f.elapsed)*Float(n)))]
                a.slot = item.slot
                a.target = item.point
            } else if pat > 0.16 { a.target = profile.handle }
        } else if tap > 0.28 { a.target = profile.handle }
    }

    func hand(_ i: Int, _ f: ActFlow, _ hip: Vec, _ head: Matrix, _ local: Matrix,
              _ profile: ActorProfile, _ hold: Float, _ down: Float,
              _ goal: inout Vec, _ pole: inout Vec, _ q: inout Quat) -> (Four,Float) {
        let back = f.trip > 2.75 && free > 0
        let approach: Float = back ? actRamp(0.105,0.20,free) : 1
        let k = hold*(1-free*approach), side: Float = i == 0 ? 1 : -1
        var grip = profile.handle
        grip.z *= side
        goal = actMix(goal,actPoint(local*f.body,grip),k)
        // 回握时先对准圆管，避开两端支架。
        let arc = back ? Vec(-0.05,-0.035,0)*approach : Vec(0,0,side*0.231)
        goal += arc*actArc(free)
        var release: Float = 0, pinch: Float = 0, spread: Float = 0
        func reach(_ pos: Vec, _ r: Float, _ turn: Quat, _ lift: Float) {
            goal = actMix(goal,pos,r)
            goal.y += lift*actArc(r)
            q = simd_slerp(q,turn,r)
            release = max(release,r)
        }
        if i == 0 && k > 0 {
            let lift = (pat+open+knock)*k
            goal += Vec(-0.113*lift,(0.23*pat+0.455*open+0.157*knock)*k,0.13*lift)
            q = actRot(0.17*lift,0.28*lift,-profile.palmAngle*hold+0.87*lift)
            spread = min(1,lift)
            release = spread
            if scratch+yawn > 0.00001 {
                // 低头时把手腕让到面颊外，指尖仍跟着耳朵和嘴走。
                var ear = actPoint(head,profile.scratch+Vec(0.064*down,0.068*sin(19*idle),0.138*down))
                ear.z = max(0.41,ear.z)
                reach(ear,scratch*k,actRot(-0.62,0.49,1.69),0.075)
                reach(actPoint(head,profile.yawn+Vec(0.183,-0.065,0.033)*down),yawn*k,actRot(-0.5,0.38,1.23),0.056)
                let around = actArc((scratch+yawn)*k)
                goal.z += (0.355+0.21*down)*around
                goal.y -= 0.12*down*around
                pole = actMix(pole,Vec(-0.72,-0.32,0.91),actRamp(0,0.28,(scratch+yawn)*k))
            }
            let beckon = max(hurry,bye,click)*k
            if beckon > 0 {
                let flick = hurryBeat*(1-bye)+wave*bye*0.81
                reach(hip+Vec(0.376+0.136*flick,0.82+0.145*bye+0.063*flick,0.846+0.25*down*hurry),beckon,
                      actRot(-0.42,-0.34+flick*0.36,1.32+flick*0.46),0.084)
                goal += Vec(0,-0.124,0.29)*(down*actArc(hurry*k))
                spread = max(spread,beckon)
            }
        }
        if i == 0 && catching > 0 {
            reach(actPoint(local*f.body,f.transfer.wrist),catching,Quat(local)*f.transfer.palm,0.13)
            // 先抽出指尖，再绕过前倾的卫衣收肘。
            let withdraw = actPeak(f.trip,2.127,2.224,2.34,2.505)
            goal += Vec(-0.12,0,0.406)*withdraw
            goal.z += 0.057*actArc(withdraw)*actRamp(2.179,2.154,f.trip)
            pinch = actPeak(f.trip,1.578,1.65,2.174,2.293)
            pole = actMix(pole,Vec(-0.15,-0.5,1),catching)
        }
        if i == 1 && press > 0 {
            let p = profile.button+Vec(0,0,0.105*(1-press))
            reach(actPoint(local*f.body,p),press,actRot(0,1.1,-0.8),0.096)
            goal.z -= 0.145*actArc(press)
            pole = actMix(pole,Vec(-0.07,-1,-0.68),press)
        }
        // 先松开拇指，掌根离开圆管再往两端摆，绕过把手支架。
        if !back && free > 0 && free < 1 {
            let use = actRamp(0.18,0.015,release)
            let slide = actRamp(0.23,0.61,free)
            let clear = actPoint(local*f.body,grip)+Vec(-0.71*free,0,side*0.22*free)
            var out = actMix(clear,goal-arc*actArc(free)*(1-slide),slide)
            out.y = actMix(clear.y,goal.y,actRamp(0.13,0.43,free))
            goal = actMix(goal,out,use)
            let open = actUnit(free/0.125), loose = use*actRamp(0.41,0.27,free)
            return (Four(actMix(k,1-open,loose)*(1-release),spread,open*loose*(1-release),0),1)
        }
        return (Four(k*(1-release),spread,pinch,i == 0 ? 0 : press),f.transfer.width)
    }
}
