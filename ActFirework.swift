// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import simd

// 切到新春版后演一次。上下车仍走原有的 ride，地面上的站位、朝向和脚步由这里给。
struct ActFirework {
    static let floor: Float = 0.87, hop: Float = 0.3, finale: Float = 4.27
    static let shuffle: Float = 0.5, sidestep: Float = 0.55
    static let grounded = hop+(ActRig.land-floor)*0.515

    // 站位和各段的起点。舞台按屏幕留白定好鞭炮在哪一侧，再把烟花的升空时刻填进来。
    struct Plan {
        let side: Float, seat: Bool, ground: Vec
        var scale: Float = 1
        var shells = [(launch: Float, burst: Float, at: Vec)]()
        let home, base, spot, back: Vec
        let homeAngle, baseAngle, spotAngle, lightAngle, watchAngle: Float
        let pocket, trot, arrive, incense, tap, lit, flee, cover, pop, joy, exit: Float
        var fuse: Float { pop-lit }
        var near: Int { side < 0 ? 0 : 1 }
        var mirror: Float { side < 0 ? 1 : -1 }
        var tip: Vec { ground+Vec(-0.416*side,1.012,0)*scale }

        init(side: Float = -1, seat: Bool = true, ground: Vec = Vec(-5.85,0,0.9)) {
            let side: Float = side < 0 ? -1 : 1
            self.side = side
            self.seat = seat
            self.ground = ground
            home = seat ? Vec(-1.41,0,2.14) : Vec(ActRig.x,0,0)
            homeAngle = seat ? 1.34 : 0
            // 站在车把前时先侧跨一步、转向外面，掏东西和看烟花都不碰车把。
            base = seat ? home : home+Vec(-0.35,0,0.75)
            baseAngle = seat ? homeAngle : 1.3
            spot = ground+Vec(-side*1.02,0,0.42)
            back = ground+Vec(-side*1.98,0,0.5)
            func face(_ a: Float) -> Float { side < 0 ? a : .pi-a }
            spotAngle = face(2.3)
            lightAngle = face(1.8)
            watchAngle = seat ? face(1.72) : 1.3
            pocket = seat ? ActFirework.grounded+0.13 : ActFirework.sidestep+0.06
            trot = pocket+1.46
            arrive = trot+min(1.4,max(0.72,simd_distance(base,spot)/3.3))
            incense = arrive+1.24
            tap = incense+0.5
            lit = tap+0.97
            flee = lit+0.26
            cover = flee+min(1.15,max(0.62,simd_distance(back,base)/4.4))
            pop = cover+0.52
            joy = pop+ActFirework.finale
            exit = joy+1.12
        }
    }

    private(set) var time: Float?, plan = Plan()
    private(set) var leaving: Float?
    // 叫停那一刻演到哪。之后只有已经腾空的那一跳接着落完，别的不再往下演。
    private(set) var halt: Float?
    private var away: Float = 0, walks = [ActWalk](), escape: ActWalk?, frozen: ActStep?

    // 上身交给表演的程度。收尾时先松开手上的事，脚下照旧走完。
    var grip: Float {
        guard let t = time else { return 0 }
        let enter = plan.seat ? actRamp(Self.grounded-0.13,Self.grounded+0.1,t) : actRamp(0,0.24,t)
        // 手里还拿着东西时先握住，等它淡没了再松手。
        var hold: Float = 0
        if let h = halt, (h >= plan.pocket+0.8 && h < plan.arrive+FireworkPose.set) || (h >= plan.incense-0.14 && h < plan.lit+0.3) {
            hold = 0.24
        }
        return enter*(1-actRamp(hold,hold+0.22,leaving ?? 0))
    }
    // 坐着时先看一眼变红的车。
    var notice: Float {
        guard let t = time, plan.seat, leaving == nil else { return 0 }
        return actPeak(t,0,0.1,Self.hop-0.04,Self.hop+0.09)
    }
    var onGround: Bool {
        guard let t = time else { return false }
        return !plan.seat || t >= Self.hop
    }

    mutating func begin(_ plan: Plan) {
        self.plan = plan
        time = 0
        leaving = nil
        halt = nil
        escape = nil
        frozen = nil
        away = 0
        walks = [
            .dash(plan.base,plan.spot,plan.baseAngle,plan.spotAngle,seconds:plan.arrive-plan.trot),
            .dash(plan.spot,plan.back,plan.spotAngle,plan.lightAngle,seconds:Self.shuffle,facing:false),
            .dash(plan.back,plan.base,plan.lightAngle,plan.watchAngle,seconds:plan.cover-plan.flee),
            .dash(plan.home,plan.base,plan.homeAngle,plan.baseAngle,seconds:Self.sidestep,facing:false)
        ]
    }

    // 随时可以叫停。还没离座就当没发生，腾空时先落地，其余从当前站位跑回去。
    mutating func interrupt() {
        guard let t = time, leaving == nil else { return }
        if plan.seat && t < Self.hop {
            time = nil
            return
        }
        leave(t)
    }
    private mutating func leave(_ t: Float) {
        let now = route(max(t,plan.seat ? Self.grounded : 0))
        let distance = simd_distance(now.at,plan.home)
        let turn = abs(now.angle-plan.homeAngle)
        leaving = 0
        halt = t
        frozen = now
        if distance < 0.02 && turn < 0.02 { away = 0; return }
        // 转身也要时间。先朝去路再转回原来的朝向时，两段都算上。
        let facing = distance > 1.2
        var spin = turn
        if facing {
            let way = atan2(plan.home.z-now.at.z,plan.home.x-now.at.x)
            let heading = way+2 * .pi*((now.angle-way)/(2 * .pi)).rounded()
            spin = max(abs(heading-now.angle)/0.42,abs(plan.homeAngle-heading)/0.42)*0.6
        }
        // 回车把前这一步走慢些，收脚时肚子不撞上车把。
        away = min(1.1,max(plan.seat ? 0.3 : 0.52,distance/4.6,0.27*spin))
        escape = .dash(now.at,plan.home,now.angle,plan.homeAngle,seconds:away,facing:facing)
    }

    mutating func advance(_ dt: Float, _ ride: inout Float) {
        guard var t = time else { return }
        t += dt
        time = t
        if leaving == nil && t >= plan.exit { leave(t) }
        if plan.seat && t < Self.grounded {
            ride = min(ActRig.land,ActRig.land-max(0,t-Self.hop)/0.515)
            return
        }
        guard let e = leaving else {
            if plan.seat { ride = Self.floor }
            return
        }
        leaving = e+dt
        let over = e+dt-away
        if !plan.seat {
            if over >= 0.24 { time = nil }
            return
        }
        // 回到上车的起点，把 ride 交还给原有的起跳。
        ride = min(ActDizzy.standRide,Self.floor+max(0,over))
        if ride == ActDizzy.standRide { time = nil }
    }

    // 落地以后的站位和脚步。
    var step: ActStep? {
        guard let t = time, onGround else { return nil }
        guard let e = leaving, t >= Self.grounded || !plan.seat else { return route(t) }
        guard let escape, var old = frozen else { return stand(plan.home,plan.homeAngle) }
        var now = escape.step(actUnit(e/away))
        // 车把就在身前，收脚时不往前冲。
        if !plan.seat { now.stop *= 0.2 }
        // 半步中途改道时，两只脚从原处抬起，不瞬移到新路线的起点。
        let k = actRamp(0,0.15,e)
        if k < 1, old.feet.count == 2, now.feet.count == 2 {
            for i in 0...1 {
                old.feet[i].sole = actMix(old.feet[i].sole,now.feet[i].sole,k)
                old.feet[i].pitch = actMix(old.feet[i].pitch,now.feet[i].pitch,k)
                old.feet[i].yaw = actMix(old.feet[i].yaw,now.feet[i].yaw,k)
            }
            now.feet = old.feet
        }
        return now
    }

    private func stand(_ at: Vec, _ angle: Float) -> ActStep {
        var s = ActStep.rest
        s.at = at
        s.angle = angle
        return s
    }
    private func route(_ t: Float) -> ActStep {
        let p = plan
        if !p.seat && t < Self.sidestep { return walks[3].step(t/Self.sidestep) }
        if t < p.trot { return stand(p.base,p.baseAngle) }
        if t < p.arrive { return walks[0].step((t-p.trot)/(p.arrive-p.trot)) }
        let shuffle = p.arrive+0.62
        if t < shuffle { return stand(p.spot,p.spotAngle) }
        if t < shuffle+Self.shuffle { return walks[1].step((t-shuffle)/Self.shuffle) }
        if t < p.flee { return stand(p.back,p.lightAngle) }
        if t < p.cover { return walks[2].step((t-p.flee)/(p.cover-p.flee)) }
        // 最后一蹦在空中转回上车的朝向。
        return stand(p.base,actMix(p.watchAngle,p.baseAngle,actRamp(p.joy+0.5,p.joy+0.86,t)))
    }
}
