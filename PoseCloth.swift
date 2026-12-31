// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import simd

private struct ClothPoint {
    var name: String, parent: String, rest: Vec, rate: Float, kind: Int, side: Vec
    var offset = Vec.zero, velocity = Vec.zero, last: Vec?, speed = Vec.zero
    mutating func advance(_ dt: Float, _ bone: Float, _ sit: Float, _ catching: Float, _ joints: inout [String:Matrix]) {
        let m = joints[parent]!
        let tip = actPoint(m,Vec(0,kind == 0 ? 0.055 : kind == 1 ? -0.36 : -0.39,0))
        var goal = Vec.zero
        if kind == 0 {
            goal = Vec(0,(0.011+0.013*side.x)*sit,0.009*side.z*sit)
        } else if kind == 2 {
            let foot = joints[parent == "shin_L" ? "foot_L" : "foot_R"]!
            let y = actPoint(m.inverse*foot,Vec(0.143*side.x,0.065,0.106*side.z)).y+bone
            let floor = max(-0.012,min(0.012,(y-0.065)*0.12))
            goal = Vec(side.x*max(0,floor)*0.16,max(-0.005,floor),side.z*0.003*sit)
        }
        if let last, dt > 0 {
            let v = (tip-last)/dt
            let next = v*min(1,6/max(0.001,simd_length(v)))
            let delta = Quat(m).inverse.act(next-speed)
            velocity -= delta*(min(1,2.2/max(0.001,simd_length(delta)))*(kind == 2 ? 0.22 : 0.13))
            speed = next
            let n = max(1,Int(ceil(dt*120))), h = dt/Float(n)
            for _ in 0..<n {
                velocity += ((goal-offset)*rate-velocity*1.36)*(rate*h)
                offset += velocity*h
            }
            let bound: Float = kind == 2 ? 0.018 : 0.011
            offset = simd_clamp(offset,Vec(-bound,-0.012,-bound),Vec(bound,goal.y+bound,bound))
        }
        last = tip
        var p = rest+offset
        if name == "cloth_body_0" { p.x = rest.x-0.041*sit }
        if kind == 1 {
            // 手掌伸出罗纹，翻腕接带时再向肘部让一点。
            let pull = parent == "armF_L" ? catching : 0
            p.y += 0.047+0.052*pull
            let radius = 0.84-0.13*pull
            joints[name] = m * .move(p.x,p.y,p.z) * .scale(radius,0.8,radius)
            return
        }
        // 纯平移保留父关节三轴，袖口和裤脚才不会缩向支点。
        let local = name == "cloth_body_0" ? actMatrix(p,actRot(0,0,0.189*sit)) : Matrix.move(p.x,p.y,p.z)
        joints[name] = m*local
    }
}

struct ActCloth {
    private var points = [ClothPoint]()
    private var pouch = ActSpring(), cord = ActSpring(), tail = ActSpring()
    init(_ profile: ActorProfile) {
        let waist = profile.waist, hem = profile.hem
        for i in 0..<4 {
            let a = Float(i) * .pi/2, side = Vec(cos(a),0,sin(a)), r = Float(i)*1.17
            points.append(ClothPoint(name:"cloth_body_\(i)",parent:"torso",
                rest:Vec(waist.x+waist.y*side.x,waist.z,waist.w*side.z),rate:24+r,kind:0,side:side))
            for key in ActRig.sides {
                points.append(ClothPoint(name:"cloth_hem_\(key)_\(i)",parent:"shin_"+key,
                    rest:Vec(hem.x+hem.y*side.x,hem.z,hem.w*side.z),rate:28+r,kind:2,side:side))
            }
        }
        for key in ActRig.sides {
            points.append(ClothPoint(name:"cloth_cuff_"+key,parent:"armF_"+key,
                rest:profile.cuff,rate:34,kind:1,side:.zero))
        }
    }

    mutating func update(_ dt: Float, _ f: ActFlow, _ w: ActStep, _ c: ActStanding, _ p: SeatPose, _ profile: ActorProfile,
                         _ sit: Float, _ crouch: Float, _ nod: Float, _ shock: Float, _ flinch: Float,
                         _ tick: Float, _ time: Float, _ joints: inout [String:Matrix], _ stunt: DizzyPose? = nil,
                         _ act: FireworkPose? = nil) {
        for i in points.indices { points[i].advance(dt,profile.bone,sit,c.catching,&joints) }
        let up = actRamp(1.34,1.695,f.ride), music = sit*p.motion
        func lag(_ i: Float) -> Float { w.move*sin(.pi*w.step-0.45-i*0.54) }
        let flick = tail.follow(sin(time*2.36)+0.4*cos(time*4.13)+flinch,dt,15,1.48)
        let loose = (1-w.move)*(1-up)+0.52*sit
        let pull = cord.follow(lag(1)+shock+sit*nod,dt,31,1.18)
        let bob = pouch.follow(lag(1)+shock,dt,24,1.34)
        let turn = actRamp(0.32,0.75,f.ride)+c.free
        let yaw = actMix(0.41*turn,-1.92,actRamp(1.4,1.64,f.ride))+0.13*lag(0)
        let pitch = actMix(-0.28-0.34*w.move-0.41*crouch-0.59*c.squat-0.084*c.catching,-1.68,up)+0.049*lag(0)
        let wrap = actRot(-1.306,-2.63-1.12*p.curl,1.19)
        var q = simd_slerp(actRot(0.75*up,yaw,pitch),wrap,actRamp(1.511,1.776,f.ride))
        var lift = 0.022+0.078*up, spread = 1-0.18*p.curl, flickUp = up
        if let a = stunt {
            let whip = actPeak(a.t,1.28,1.94,2.1,2.42)
            let wrap = actRot(-1.306,-2.63-0.82*actRamp(1.21,2.08,a.t),1.19+0.16*whip)
            let trail = actRot(0,0.41,-0.45-0.17*a.pat)
            let tip = simd_slerp(wrap,trail,actRamp(3.33,4.49,a.t))
            q = simd_slerp(q,tip,a.weight)
            spread = actMix(spread,1,a.weight)
            lift = actMix(lift,0.022+0.078*a.seat,a.weight)
            flickUp = actMix(up,a.seat,a.weight)
        }
        if let a = act {
            // 害怕时尾巴夹向身后，吓一跳和欢呼时甩起来。
            q = simd_slerp(q,actRot(0,0.3,-1.15),a.tuck*a.grip)
            // 蹲得越低翘得越高，尾巴不进地面。甩的时候只往上甩。
            q *= actRot(0,0,-(1.6*max(0,a.squat)+0.7*a.perk+0.5*a.whip*(0.5+0.5*sin(13*a.t)))*a.grip)
        }
        var m = joints["hip"]! * actMatrix(profile.tail[0]+Vec(0,lift,0),q) * .scale(1,1,spread)
        joints["sway_tail_1"] = m
        for i in 1...4 {
            let n = Float(i), gain = (2-1.72*p.curl)/4, offset = 0.51*n
            var ry = gain*(0.08*lag(n)+0.06*music*sin(tick-offset)+0.074*loose*flick)+p.tail*n/4
            var rz = (i == 1 ? 0.1 : i == 2 ? 0.06 : 0)*flickUp + gain*(0.038*lag(n)+0.038*music*cos(tick-offset))
            if let a = stunt {
                let flap = sin(10*a.t-offset)*actPeak(a.t,0.18,1.55,2.34,3.16)
                ry = actMix(ry,0.074*flap,a.weight)
                rz += a.weight*(0.062*flap-0.093*a.hit)
            }
            m *= actMatrix(profile.tail[i],actRot(0.036*lag(n),ry,rz))
            joints["sway_tail_\(i+1)"] = m
        }
        let torso = joints["torso"]!, head = joints["head"]!
        for i in 0...1 {
            let n = Float(i), s: Float = i == 0 ? 1 : -1, key = ActRig.sides[i]
            let flick = music*pow(max(0,cos(tick*0.5-n*0.32)),9)*sin(4*tick-n*0.7)
                + pow(max(0,cos(time*(1.57+n*0.45)-2-n)),19)*sin(24*time-n)
            let x = 0.018*lag(n)+0.194*flick-0.052*nod-0.22*flinch-0.13*c.first-0.085*c.next
                + 0.18*c.yawn+(i == 0 ? -0.15 : 0.09)*c.listen
            var ear = actRot(s*x,0,-0.024*lag(n)+0.106*flick+0.09*shock)
            var string = actRot(0.088*lag(n)+0.055*music*sin(tick-n),0,0.064*w.move+0.05*pull)
            if let a = stunt {
                let lag = sin(10*a.t-n)*actPeak(a.t,0,0.88,1.79,2.24)+1.4*a.hit+0.78*a.twitch
                ear *= actRot(-0.238*s*lag*a.weight,0,0.11*lag*a.weight)
                string *= actRot(0.39*lag*a.weight,0,0.29*abs(lag)*a.weight)
            }
            if let a = act { ear *= actRot(-0.42*s*a.flat*a.grip,0,-0.3*a.flat*a.grip) }
            joints["sway_ear"+key] = head*actMatrix(profile.ears[i],ear)
            joints["sway_cord_"+key] = torso*actMatrix(profile.cords[i],string)
        }
        if let a = stunt, a.tug > 0 {
            let lower = a.weight*a.tug*actRamp(5.26,5.44,a.t)
            for key in ["cloth_body_0","cloth_body_1","cloth_body_3"] {
                joints[key]! *= .move(0.042*lower,-0.104*lower,0)
            }
        }
        let bag = actRot(0,0,1.08*sit+0.065*w.move+0.06*bob+p.bag)
            * actRot(-0.12*sit+0.053*bob-0.17*p.curl,0,0) * actRot(0,-0.032*lag(0)-1.04*sit-0.34*p.curl,0)
        var strap = profile.bag
        if let a = stunt {
            // 撑地前先提收斜挎包，起身再松回胸前。
            let tuck = a.weight*actPeak(a.t,3.01,3.29,3.59,3.92)
            strap += Vec(-0.067,0.17,-0.019)*tuck
        }
        joints["sway_bag"] = torso*actMatrix(strap,bag)
    }
}
