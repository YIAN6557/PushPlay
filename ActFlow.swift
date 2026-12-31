// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import simd

// 只有位移和交接占用主时钟。触碰、换歌和听到第一拍可随时叠加。
final class ActFlow {
    enum Part { case hidden, enter, open, browse, choose, wait, beat, park, reopen, leave }
    private(set) var part = Part.hidden, mode = StageMode.hidden
    private(set) var car = CarPose(claw:actMatrix(ActTransfer.home)), body = identity
    private(set) var flap: Float = 0, grip: Float = 0, pitch: Float = 0
    private(set) var elapsed: Float = 0, ride: Float = 0, seated: Float = 0
    private(set) var reaction: Float = 99, music: Float = 99, next: Float = 99, stopped: Float = 99
    private(set) var transfer: ActTransfer, hover: Int?, settled = true
    private var wheel: Float = 0, brake: Float = 0, origin: Float = 0, delay: Float = 0, duration: Float = 0
    private var startRide: Float = 0, opening: Float = 0, route: ActWalk?, descending = false
    private var queued: Cue?, parking = false, resting = false, hurry: Float = 1
    private var x: Float { car.root.columns.3.x }
    private var scale: Float { car.root.columns.0.x }
    private var browseX: Float = 0, parkX: Float?
    static let parkScale: Float = 0.57
    static let parkInset: CGFloat = 1.99
    var dizzy = ActDizzy()
    var firework = ActFirework()
    var visibleSlots: UInt8 = 0x3f
    var trackingFlight: Bool { part == .open && visibleSlots != 0 }

    init(profile: ActorProfile = .raccoon) {
        transfer = ActTransfer(pinch:profile.pinch,palmAngle:profile.palmAngle)
    }
    private var parkingProgress: Float { actUnit((1-scale)/(1-Self.parkScale)) }
    private func corner(_ half: Float) -> Float { parkX ?? (max(3,min(100,half))-Float(Self.parkInset)) }

    // 拖动直接平移。拔屏或工作区改变时，按同一时刻换算新路线。
    func place(half: Float, browse: Float, park: Float) {
        browseX = browse
        parkX = park
        guard mode != .hidden else { return }
        guard route != nil else {
            car.root.columns.3.x = actMix(browse,park,parkingProgress)
            return
        }
        let a, b, s, end: Float
        switch part {
        case .enter: (a,b,s,end) = (-half-3.35,browse,1,1)
        case .park: (a,b,s,end) = (browse,park,1,Self.parkScale)
        case .reopen: (a,b,s,end) = (park,browse,Self.parkScale,1)
        case .leave: (a,b,s,end) = (actMix(browse,park,parkingProgress),half+5.5*scale,scale,scale)
        default: return
        }
        let path = ActWalk.travel(a,b,s,end,duration)
        route = path
        brake = b < a ? -1 : 1
        let step = path.step(actUnit((elapsed-delay)/duration))
        car.root = Matrix.move(step.cartX,0,0) * .scale(step.scale,step.scale,step.scale)
    }
    var trip: Float { part == .choose ? elapsed : 0 }
    private var firstBrace: Float = 0
    private let downRate: Float = 0.515
    private var inAir: Bool { part == .park && ride >= 1.125 && ride < ActRig.land }
    var support: Float {
        dismount && descending ? actMix(firstBrace,1,actRamp(0,0.205,elapsed)) : actRamp(0.37,0.134,seated)
    }
    var dismount: Bool { ride > 0 && (part == .reopen || part == .leave) }
    var waiting: Bool { part == .wait || (part == .park && ride == 0 && !parking && route == nil) }

    func cue(_ signal: Cue, half: Float) {
        switch signal {
        case .touched: reaction = 0; return
        case .nextSong: next = 0; return
        case .pause: return
        case .resume: music = 0; return
        case .hover(let i): hover = i.flatMap { (0..<6).contains($0) ? $0 : nil }; return
        case .firstBeat:
            music = 0
            if part == .park { settled = ride == ActRig.land; return }
            if part != .wait && part != .beat { return }
        default: break
        }
        // 手还捏着磁带或脚正在跨步，沿原路尽快落稳再换方向。
        if inAir || (!settled && (part == .choose || route != nil)) {
            queued = signal
            return
        }
        hover = nil
        car.chosenTape = nil
        let hiding = mode == .hidden
        elapsed = 0
        settled = false
        route = nil
        origin = car.lid
        startRide = ride
        opening = 0
        parking = false
        resting = false
        delay = 0
        let half = parkX == nil ? max(3,min(100,half)) : half
        func travel(_ to: Float, _ size: Float, _ seconds: Float) {
            route = ActWalk.travel(x,to,scale,size,seconds)
            duration = seconds
            brake = to < x ? -1 : 1
        }
        switch signal {
        case .enter:
            part = .enter
            mode = .entering
            if hiding {
                car.root = .move(-half-3.35,0,0)
                stopped = 99
            }
            travel(browseX,1,min(3.4,max(0.9,(abs(browseX-x)-0.5)/3.95)))
        case .open:
            part = .open
            mode = .select
        case .browse:
            part = .browse
            mode = .select
            settled = origin == 1
        case .choose(let i):
            part = .choose
            mode = .inserting
            transfer = ActTransfer(pinch:transfer.pinch,palmAngle:transfer.palmAngle,slot:max(0,min(i,5)))
        case .waitLoading:
            part = .wait
            mode = .inserting
            settled = true
        case .firstBeat: part = .beat
        case .park, .rest:
            // 没人选带时也停到角落，不等音乐就坐上去。
            if case .rest = signal { resting = true }
            part = .park
            mode = .parking
            delay = origin*0.39
            let to = corner(half)
            travel(to,Self.parkScale,min(2.6,0.78+abs(to-x)/4.1))
        case .reopen, .leave:
            firstBrace = actRamp(0.37,0.134,seated)
            descending = ride >= ActRig.land
            opening = descending ? 0.102 : 0
            if reaction < 0.33 { opening = max(opening,0.33-reaction) }
            delay = opening + (descending ? ride*downRate : (ride > 0 ? ride+0.05 : 0))
            if case .leave = signal {
                part = .leave
                mode = .leaving
                delay += max(0.36*origin,0.26)
                let to = half+5.5*scale
                // 留出下车、合盖时间。选带时舞台还要先收带 0.58 秒。
                travel(to,scale,min(2.45,3.46-delay,max(0.91,(to-x)/5.5)))
            } else {
                part = .reopen
                mode = .entering
                if abs(x-browseX) < 0.0001 && abs(scale-1) < 0.0001 {
                    duration = 0.34
                } else { travel(browseX,1,min(2.4,0.658+abs(x-browseX)/11)) }
            }
        default: break
        }
    }

    func advance(_ dt: Float, half: Float, playing: Bool, low: Float, tape: Matrix?) -> ActStep {
        let speed: Float = inAir || (part == .choose && elapsed > 2.22) ? 1 : 1.48
        hurry += ((queued == nil ? 1 : speed)-hurry)*(1-exp(-dt*14))
        let tick = dt*hurry
        elapsed += tick
        reaction += dt
        music += dt
        next += dt
        stopped += tick
        let wasDizzy = dizzy.time != nil || firework.time != nil
        dizzy.advance(dt,&ride)
        firework.advance(dt,&ride)
        var w = ActStep.rest
        var slope: Float = 0
        if let path = route, elapsed >= delay {
            let k = actUnit((elapsed-delay)/duration)
            let a = path.step(k)
            wheel -= 2*(a.cartX-x)/((a.scale+scale)*0.429)
            car.wheels = wheel
            car.root = Matrix.move(a.cartX,0,0) * .scale(a.scale,a.scale,a.scale)
            slope = brake*(0.016*sin(.pi*actRamp(0,0.155,k))-0.023*sin(.pi*actRamp(0.805,1,k)))
            w = a
            w.at = Vec(ActRig.x,0,0)
            if k >= 1 {
                stopped = 0
                route = nil
                settled = part != .park
                if part == .leave { mode = .hidden }
            }
        }
        switch part {
        case .open, .browse:
            car.lid = actMix(origin,1,actRamp(0.08,0.54,elapsed))
            settled = elapsed >= (part == .open ? 1.38 : 0.54) || part == .browse && origin == 1
        case .choose:
            car.lid = actMix(origin,1,actRamp(0,0.22,elapsed))*(1-actRamp(2.42,2.72,elapsed))
            if elapsed < 2.34 {
                w = ActWalk.insert.step(actRoll((elapsed-0.088)/1.182))
            } else { w = ActWalk.retreat.step(actRoll((elapsed-2.34)/0.592)) }
            settled = elapsed >= 2.94
        case .beat: settled = elapsed >= 0.37
        case .park:
            car.lid = origin*(1-actRamp(0,0.39,elapsed))
            if route == nil {
                mode = .corner
                let target = corner(half)
                car.root.columns.3.x += (target-x)*(1-exp(-dt*14))
                if ride == 0 && stopped >= 0.27 && (resting || playing && music >= 0.25) { parking = true }
                if parking && !wasDizzy { ride = min(ActRig.land,ride+tick) }
                settled = ride == ActRig.land || !parking && !playing && stopped >= 0.27
            }
        case .reopen, .leave:
            // 蹬地前改主意，先卸力再循原步退回。离地后则先落座。
            let e = max(0,elapsed-opening)
            let back = descending ? e/downRate : (e < 0.1 ? 5*e*e : e-0.05)
            ride = max(0,startRide-back)
            if part == .reopen {
                let end = delay+duration
                car.lid = actMix(origin,1,actRamp(end-0.28,end-0.01,elapsed))
                if route == nil && elapsed >= end { settled = true }
            } else { car.lid = origin*(1-actRamp(delay-0.36,delay,elapsed)) }
        default: break
        }
        if ride > 0 {
            let path = dismount && descending ? ActWalk.down : ActWalk.board
            w = path.step(actRoll((ride-0.078)/0.95))
        }
        if let step = firework.step { w = step }
        seated = ride >= ActRig.land ? seated+dt : 0
        var spring = sin(seated*20)*pow(max(0,1-seated/0.6),3)
        if dizzy.time != nil { spring += dizzy.bump }
        pitch = 0.021*spring+slope-brake*sin(stopped*22)*0.045*max(0,0.42-stopped)
        body = Matrix.move(0,-spring*0.103,0) * .rotate(pitch) * .scale(1,1+0.005*low,1)
        if part == .choose {
            car.chosenTape = transfer.frame(elapsed,tape,body)
            car.drawer = transfer.drawer
            car.claw = actMatrix(transfer.claw)
            grip = transfer.grip
            flap = transfer.flap
        }
        if let signal = queued, settled || (route == nil && part == .park && ride == 0) {
            hurry = 1
            queued = nil
            cue(signal,half:half)
        }
        return w
    }
}
