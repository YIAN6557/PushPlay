// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import simd

final class ActPlayer {
    let profile: ActorProfile
    let face: ActFace, listening: Listening
    private var c: ActStanding, cloth: ActCloth
    private var time: Float = 0, strength: Float = 0, presence: Float = 0
    private var shoulder = ActSpring(), headLag: Quat?, heading: Float?, follow: Float = 0
    private var elbows = [Vec.zero,Vec.zero]
    private var stepTime: Float = 0
    private(set) var joints = [String:Matrix](), weights = [String:Float]()
    private(set) var action = "", posture = ""
    private(set) var props: ActProps?
    init(seed: UInt64, profile: ActorProfile) {
        precondition(profile.ears.count == 2 && profile.cords.count == 2 && profile.curl.count == 2 && profile.tail.count == 5)
        self.profile = profile
        cloth = ActCloth(profile)
        face = ActFace(seed:seed ^ 0x7349)
        listening = Listening(seed:seed)
        c = ActStanding(seed:seed ^ 0xF814)
        joints.reserveCapacity(56)
        weights.reserveCapacity(45)
    }

    func pose(_ dt: Float, _ f: ActFlow, _ w: ActStep, _ pulse: Pulse, _ playing: Bool, _ input: PerformanceInput) {
        time += dt
        stepTime = dt
        let night = input.hour >= 23 || input.hour < 6
        c.step(dt,f,night)
        let ride = f.ride, sit = actRamp(1.36,ActRig.land,ride), air = actRamp(1.18,1.355,ride)
        let hold = 1-actRamp(0,0.17,ride), q = actUnit((ride-1.18)/0.64), arc = actArc(q)
        let crouch = actPeak(ride,0.928,1.101,1.101,1.193), push = actRamp(1.111,1.18,ride)*(1-air)
        let swing = sin(.pi*w.step)*w.move, bounce = cos(2 * .pi*w.step)*w.move
        let stride = -cos(.pi*w.step)*w.move*w.direction
        let beat = Float(pulse.beat), phase = beat * .pi
        let drive = playing && pulse.live ? actUnit(0.075+Float(0.96*pulse.energy+0.21*pulse.low)) : 0
        strength += (drive-strength)*(1-exp(-dt*(drive > strength ? 36 : 5)))
        presence += ((playing ? 1 : 0)-presence)*(1-exp(-dt*(playing ? 6 : 4)))
        // 放烟花前先坐正再跳，歪着、抱着尾巴时起跳会闪一下。
        let leave = f.dismount || f.firework.time != nil
        let p = listening.update(sit:sit,dt:dt,playing:playing,dismount:leave,beat:beat,pulse:pulse,
                                 energy:strength*presence*actRamp(0.12,0.36,f.music),night:night,reaction:f.reaction)
        var landing = actPoint(f.body,profile.seat)
        if let t = f.dizzy.time {
            landing.y += 0.003*actPeak(t,6.34,6.66,6.88,6.97)
        }
        let stunt = f.dizzy.weight > 0 ? DizzyPose(f.dizzy,landing) : nil
        let warn = f.dizzy.warning
        let recover = f.dizzy.recovery < 0.5 ? actPeak(f.dizzy.recovery,0,0.09,0.32,0.5)*sin(38*f.dizzy.recovery) : 0
        action = stunt?.name ?? p.action
        let act = f.firework.time == nil ? nil : FireworkPose(f.firework,w.at,w.angle,profile)
        if let act { action = act.name }
        posture = p.pose
        let energy = p.motion, rest = sit*(1-presence)
        var angle = actMix(w.angle,1.51,sit)
        let flinch = actPeak(f.reaction,0,0.091,0.11,0.39)
        let breath = sin(time*2.51+0.31*sin(time*0.68))
        let shift = (1-w.move)*hold*(1-c.free)*sin(time*1.14+0.42*sin(time*0.57))
        let fraction = beat-floor(beat)
        let hit = actRamp(0.5,1,fraction)+actRamp(0.42,0,fraction)
        let nod = hit*(0.87+0.13*cos(phase))*energy*(0.47+0.53*sit)*p.nodScale+0.74*c.drop
        let rock = sin(phase*0.5)*sit*energy*p.rock
        let shock = sin(f.seated*18)*actRamp(0.42,0,f.seated)
        let brace = actRamp(1.49,1.736,ride)*f.support
        let sway = -0.061*swing+0.018*rock+p.shift+0.029*shift+0.045*c.toe-0.036*w.direction*w.start
            + 0.055*c.peek-0.039*c.scratch+0.046*c.catching-0.076*c.press

        var pos = Vec(actMix(w.at.x,landing.x,q),0,actMix(w.at.z,landing.z,actRamp(1.48,1.82,ride)))
        if let a = stunt {
            pos = actMix(pos,a.at,a.weight)
            angle = actMix(angle,a.angle,a.weight)
        }
        let root = actMatrix(pos,Quat(angle:-angle,axis:actUp)), local = root.inverse
        joints[profile.root] = root
        var focus = FaceInput(dt:dt,time:time,beat:beat,energy:energy,ride:ride,sit:sit,move:w.move,
            reaction:f.reaction,angle:angle,group:pos,mode:f.mode,playing:playing,waiting:f.waiting,
            night:night,dismount:f.dismount,pointer:input.pointer,look:p.look,face:p.face,pulse:pulse)
        focus.viewer = input.lens.eye(f.car.root)
        c.focus(&focus,f,profile)
        if f.dizzy.time != nil || act != nil { focus.pointer = nil }
        let gaze = face.watch(focus,profile)
        var hipQ = actRot(0.043*swing,0.101*stride+0.013*shift+p.pivot,0)
        let advance = w.direction*(0.046*w.stop-0.024*w.start)-0.048*crouch+0.08*w.stop-0.047*w.start
            + 0.045*c.settle+0.014*c.peek-0.046*c.first-0.141*c.squat+0.041*c.catching-0.043*c.brace
        var ground = profile.pelvis+0.009*breath-0.027*nod-0.049*w.move-0.034*bounce-0.26*crouch+0.059*push
            - 0.112*w.start-0.065*w.stop+0.009*flinch-0.024*c.settle-0.032*c.peek-0.035*c.listen
            - 0.067*c.brace-0.053*c.catching-0.355*c.squat+0.024*c.open
        if let act { ground += act.air-act.squat*act.grip }

        // 两只鞋已定，允许骨盆为较远的一只再下沉一点。
        let reach = 2*profile.bone-0.001
        var feet = w.feet
        for i in 0...1 {
            let s: Float = i == 0 ? 1 : -1
            if let t = f.dizzy.time { feet[i].sole.y += 0.0025*actPeak(t,5.6,5.68,6.14,6.26) }
            if let act, act.air > 0 {
                // 离地时脚尖最后走，腿略收。
                feet[i].sole.y += act.air*(1.08+0.1*s)
                feet[i].pitch -= min(0.5,3*act.air)
            }
            feet[i].pitch += (i == 0 ? 0 : c.footBeat*0.195)-push*(i == 0 ? 0.25 : 0.194)
            let d = feet[i].ankle(i,profile)-hipQ.act(Vec(0,0,s*profile.hipRadius))-Vec(advance,0,sway)
            ground = min(ground,d.y+sqrt(max(0.001,reach*reach-d.x*d.x-d.z*d.z)))
        }
        let height = actMix(ground,landing.y,q)+arc*1.12
        var hip = Vec(advance,height,sway)
        if let a = stunt {
            hip = actMix(hip,Vec(0,a.height,a.shift),a.weight)
            hipQ = simd_slerp(hipQ,Quat(),a.weight)
        }
        if let act { hip += Vec(act.lunge,0,act.shift)*act.grip }
        joints["hip"] = root*actMatrix(hip,hipQ)
        let lean = actMix(-0.12-0.104*w.move-0.04*nod-0.11*w.start-0.076*w.stop,0.06-0.09*nod,sit)+p.lean+0.105*rest
        let target = -0.057*w.start-0.085*w.stop-0.08*c.peek-0.128*c.listen-0.12*c.settle+0.157*c.yawn
            + 0.156*c.first+0.09*c.next-0.134*c.drop+0.068*c.open-0.079*c.pat+0.07*c.scratch
            + 0.033*c.hurryBeat-0.14*c.catching-0.443*c.squat-0.093*c.press+0.048*c.fly
        let roll = p.roll-0.031*swing+0.064*rock+rest*0.09-0.018*shift+0.112*c.listen-0.085*c.scratch+0.157*c.press+0.063*c.hurry
        let pitch = lean-crouch*0.32+arc*0.14-0.106*shock-0.086*gaze.dip+0.015*breath+0.044*flinch
        let down = face.tracking > 0 ? face.tracking * actRamp(0,-0.34,gaze.pitch) : 0
        let bend = down * (0.055 + 0.55 * max(0,pitch))
        let chest = roll * (1-0.55*down*p.rear)
        var torsoQ = actRot(actMix(chest,0.204,brace),-stride*0.095+gaze.turn+p.twist,pitch+shoulder.follow(target,dt,30,1.67)-bend)
        if warn > 0 { torsoQ *= actRot(0.187*warn*sin(time*10),0,0.072*warn*cos(time*10)) }
        if let a = stunt { torsoQ = simd_slerp(torsoQ,actRot(a.roll,a.twist,a.lean),a.weight) }
        if let act { torsoQ = simd_slerp(torsoQ,act.torso,act.grip*act.body)*simd_slerp(Quat(),act.tip,act.grip) }
        joints["torso"] = root*actMatrix(hip,torsoQ)

        // 头比肩慢半拍。转弯时颈部稍向反侧让，避免帽檐一帧扫过整张脸。
        let tilt = gaze.tilt+0.037*p.curl-0.09*rock-0.055*swing+0.115*rest+p.tilt
        let chin = profile.chin+gaze.pitch+bounce*0.044+0.017*breath+p.chin+0.2*rest-crouch*0.25+arc*0.18-0.155*shock-0.198*gaze.dip
        // 看鼠标时收掉后仰，低头一端给节拍留一点余量。
        let aim = actRot(actMix(tilt,chest,0.48*down*sit),gaze.yaw+0.039*stride,chin-face.tracking*(p.chin+0.2*rest))
        var headQ = followHead(aim,angle,nod*(1-0.58*down),max(p.face["closed"] ?? 0,c.yawn,crouch),dt)
        if warn > 0 {
            let tipsy = actRot(0.272*sin(time*10-0.65),0.23+0.2*sin(time*7),0.203+0.108*cos(time*10))
            headQ = simd_slerp(headQ,tipsy,warn)
        }
        if recover != 0 { headQ *= actRot(0.08*recover,0.4*recover,0) }
        if let a = stunt { headQ = simd_slerp(headQ,a.head,a.weight) }
        if let act { headQ = simd_slerp(headQ,act.head,act.look) }
        var neck = profile.neck-0.024*hold+0.009*breath-0.024*shock
        if face.tracking > 0 {
            // 在下巴的法线上量绳结和前领的高度，后仰或偏肩时才垫高颈根。
            let up = torsoQ.inverse.act(headQ.act(actUp))
            let cord = max(dot(up,profile.cords[0]),dot(up,profile.cords[1])) + 0.046*max(0,up.x) + 0.024
            let collar = max(dot(up,Vec(0.36,0.71,0.245)),dot(up,Vec(0.281,0.714,-0.273)),
                             dot(up,Vec(0.271,0.759,0.328))) + 0.006
            let gap = max(cord,collar)/max(0.6,up.y) - neck
            neck += face.tracking * min(0.868-neck,0.5*(gap+hypot(gap,0.016)))
        }
        if let a = stunt { neck = actMix(neck,0.791-0.053*a.hit,a.weight) }
        if let act { neck -= act.shrug*act.grip }
        let head = actMatrix(hip+torsoQ.act(Vec(0,neck,0)),headQ)
        let skull = root*head
        joints["head"] = skull

        let spine = Spine(root:root,local:local,hip:hip,hipQ:hipQ,torso:torsoQ,head:head,sit:sit,arc:arc,down:down,stunt:stunt,act:act)
        for i in 0...1 {
            let (knee,kick) = leg(i,spine,p,feet[i],phase,air,height-ground)
            arm(i,spine,p,f,knee,kick,landing.y,beat,stride,hold,brace)
        }
        p.props(profile:profile,head:skull,handR:joints["hand_R"]!,joints:&joints)
        var clothSeat = sit
        if let a = stunt {
            let cap = skull.inverse*joints["brim"]!
            let turn = simd_slerp(Quat(cap),Quat(a.brim),a.weight)
            joints["brim"] = skull*actMatrix(actMix(actPoint(cap),actPoint(a.brim),a.weight),turn)
            clothSeat = actMix(sit,a.seat,a.weight)
            if let snack = joints[profile.cookie] {
                let r = 1-a.weight
                joints[profile.cookie] = r > 0 ? snack * .scale(r,r,r) : nil
            }
        }
        if let act {
            // 两手按着帽檐往下压一点。
            let k = act.cap*act.grip
            joints["brim"] = joints["brim"]! * actMatrix(Vec(0.012*k,-0.045*k,0),actRot(0,0,-0.07*k))
            props = act.props(joints)
        } else if props != nil { props = nil }
        cloth.update(dt,f,w,c,p,profile,clothSeat,crouch,nod,shock,flinch,phase,time,&joints,stunt,act)
        face.apply(head:skull,profile:profile,joints:&joints,weights:&weights,dizzy:f.dizzy,act:act)
    }

    private func followHead(_ aim: Quat, _ angle: Float, _ nod: Float, _ closed: Float, _ dt: Float) -> Quat {
        headLag = simd_slerp(headLag ?? aim,aim,1-exp(-dt*21))
        var headQ = headLag! * actRot(0,0,-0.107*nod)
        let r = Matrix(headQ)
        let diff = atan2(r.columns.0.y,r.columns.1.y)-0.104+0.5*closed + face.tracking*(0.279-0.5*closed)
        headQ *= actRot(0,0,0.5*(hypot(diff,0.08)-diff))
        let yaw = atan2(r.columns.2.x,r.columns.2.z)-angle
        if let last = heading {
            let limit = 8.3*dt
            follow = min(last+limit,max(last-limit,yaw+follow*exp(-12*dt)))-yaw
            headQ = Quat(angle:follow,axis:actUp)*headQ
        }
        heading = yaw+follow
        return headQ
    }

    // 四肢从同一帧的躯干出发，先算膝盖，再把手搭上去。
    private struct Spine {
        let root, local: Matrix, hip: Vec, hipQ, torso: Quat, head: Matrix
        let sit, arc, down: Float
        let stunt: DizzyPose?
        let act: FireworkPose?
    }

    private func leg(_ i: Int, _ spine: Spine, _ p: SeatPose, _ foot: ActFoot,
                     _ phase: Float, _ air: Float, _ lift: Float) -> (Vec,Float) {
        let key = ActRig.sides[i], s: Float = i == 0 ? 1 : -1
        let hip = spine.hip, hipQ = spine.hipQ, sit = spine.sit, arc = spine.arc, energy = p.motion
        let leg = hip+hipQ.act(Vec(0,0,s*profile.hipRadius))
        let kick = s*cos(phase)*energy*(i == 0 ? 1 : 0.83)
        let a = p.leg(s,energy,phase)
        let thigh = a.thigh+actMix(-0.737,-0.025+kick*0.06,sit)+arc*(0.695+s*0.25)
        let shin = a.swing+actMix(-0.29*arc,0.34+kick*0.34+energy*(0.31+sin(phase*0.5)*0.04),sit)
        var knee = leg + simd_normalize(Vec(cos(thigh),sin(thigh),s*0.218+a.spread))*profile.bone
        var ankle = knee + simd_normalize(Vec(sin(shin),-cos(shin),s*0.057+a.drift))*profile.bone
        if air < 1 {
            let pos = foot.ankle(i,profile)+Vec(0,lift,0)
            let bend = actMix(Vec(1,0,s*0.14),simd_normalize(knee-leg),air)
            (knee,ankle) = solve(leg,actMix(pos,ankle,air),bend,i,0)
        }
        var shoe = actRot(0,-foot.yaw-a.toe-s*0.076*air,actMix(foot.pitch,-0.16+shin*0.8,air))
        if let d = spine.stunt {
            let (target,pitch,yaw) = d.leg(i,profile,hip)
            let pole = simd_normalize(knee-leg)
            let bend = actMix(pole,Vec(1,0.58*d.seat,s*0.21),d.weight)
            (knee,ankle) = solve(leg,actMix(ankle,target,d.weight),bend,i,0)
            shoe = simd_slerp(shoe,actRot(0,-yaw,pitch),d.weight)
        }
        limb(spine.root,key,leg,knee,ankle,shoe,false)
        let v = hipQ.inverse.act(knee-leg)
        weights["fix_hip_"+key] = actRamp(0.28,1.66,atan2(v.x,-v.y))
        return (knee,kick)
    }

    private func arm(_ i: Int, _ spine: Spine, _ p: SeatPose, _ f: ActFlow, _ knee: Vec, _ kick: Float,
                     _ padHeight: Float, _ beat: Float, _ stride: Float, _ hold: Float, _ brace: Float) {
        let key = ActRig.sides[i], s: Float = i == 0 ? 1 : -1
        let hip = spine.hip, torsoQ = spine.torso, head = spine.head, local = spine.local
        let sit = spine.sit, arc = spine.arc, ride = f.ride, dt = stepTime
        let shoulder = hip+torsoQ.act(Vec(profile.shoulder.x,profile.shoulder.y,s*profile.shoulder.z))
        let sweep = actPeak(ride,0.87,1.077,1.124,1.28)
        let toss = actRamp(1.08,1.45,ride)*(1-actRamp(1.46,1.81,ride))
        // 退到把手前，先收小摆臂，再抬起手腕。
        let pump = 0.294-0.198*actRamp(2.57,2.75,f.trip)
        var goal = hip+Vec(0.18-stride*s*pump-sweep*0.44+arc*0.32,
            -0.046+0.084*c.free+toss*(0.91+s*0.23),s*(0.52+0.246*c.free+0.18*toss))
        var pole = Vec(-0.49,-1,s*0.41), lap = Quat(), wrist = actRot(0,0,-profile.palmAngle*hold)
        if sit > 0 {
            let pad = Vec(profile.pad.x,padHeight-profile.pad.y-profile.pad.z*s*f.pitch,s*profile.pad.z)
            let onLap = p.paw(i,profile:profile,knee:knee,hip:hip,head:head,torso:torsoQ,kick:kick,
                              elbow:&pole,wrist:&lap,pad:pad,beat:beat,down:spine.down)
            goal = actMix(goal,onLap,sit)
            pole = actMix(Vec(-0.49,-1,s*0.41),pole,sit)
        }
        let loose = (goal,pole,wrist)
        var (fingers,width) = c.hand(i,f,hip,head,local,profile,hold,spine.down,&goal,&pole,&wrist)
        // 从车把前开演时手先离开车把，空着的手随步子摆。
        if let a = spine.act, sit == 0 {
            goal = actMix(goal,loose.0,a.grip)
            pole = actMix(pole,loose.1,a.grip)
            wrist = simd_slerp(wrist,loose.2,a.grip)
            fingers *= 1-a.grip
            width *= 1-a.grip
        }
        if sit > 0 { wrist = simd_slerp(wrist,lap,sit) }
        if i == 0 && brace > 0 {
            let pad = actPoint(local*f.body,profile.brace)
            let flat = actMix(pad,Vec(-0.12,pad.y,0.62),actRamp(1.82,1.73,ride))
            goal = actMix(goal,flat,brace)+Vec(0,0.225,0.217)*actArc(brace)
            pole = actMix(pole,Vec(-0.79,-0.35,0.75),brace)
            wrist = simd_slerp(wrist,actRot(0,-0.84,-0.12),brace)
        }
        var fingersPose = p
        if let a = spine.stunt {
            let (open,pinch) = a.hand(i,profile,hip,head,torsoQ,&goal,&pole,&wrist)
            for (name,want) in [("spread_",open),("pinch_",pinch),("snap_",0),("grip_",0),("point_",0)] {
                fingersPose.fingers[name+key] = actMix(p.fingers[name+key] ?? 0,want,a.weight)
            }
        }
        var held: Float = 0
        if let a = spine.act {
            let v = a.hand(i,profile,hip,head,torsoQ,&goal,&pole,&wrist)
            held = v.weight
            for (name,want) in [("spread_",v.spread),("pinch_",v.pinch),("snap_",0),("grip_",v.grip),("point_",0)] {
                fingersPose.fingers[name+key] = actMix(fingersPose.fingers[name+key] ?? 0,want,held)
            }
        }
        var (elbow,hand) = solve(shoulder,goal,pole,i,dt)
        // 腾空中的手先随肩摆，再让前臂追上。每段仍保持原骨长。
        if ride > 0.2 && (sit < 1 || f.dismount || f.seated < 0.52), dt > 0 {
            func sweepArm(_ name: String, _ d: Vec) -> Vec {
                guard let old = joints[name+key] else { return d }
                let previous = Quat(local).act(Quat(old).act(-actUp))
                let turn = Quat(from:previous,to:simd_normalize(d))
                let limit = 18*dt
                if turn.angle <= limit { return d }
                return Quat(angle:limit,axis:turn.axis).act(previous)*profile.bone
            }
            let fore = sweepArm("armF_",hand-elbow)
            elbow = shoulder+sweepArm("armU_",elbow-shoulder)
            hand = elbow+fore
        }
        limb(spine.root,key,shoulder,elbow,hand,wrist,true)
        paw(key,s,fingers,fingersPose,max(sit,spine.stunt?.weight ?? 0,held),width)
    }

    private func solve(_ start: Vec, _ target: Vec, _ pole: Vec, _ i: Int, _ dt: Float) -> (Vec,Vec) {
        let v = target-start, len = max(0.000001,simd_length(v)), axis = v/len
        let d = min(2*profile.bone-0.00001,len)
        let side = pole-axis*simd_dot(pole,axis)
        var bend = simd_length_squared(side) > 1e-8 ? simd_normalize(side) : Vec(1,0,0)
        if dt > 0 {
            let old = elbows[i]-axis*simd_dot(elbows[i],axis)
            if simd_length_squared(old) > 0.0005 {
                let prev = simd_normalize(old), limit = dt*10
                let angle = atan2(simd_dot(simd_cross(prev,bend),axis),simd_dot(prev,bend))
                bend = Quat(angle:min(limit,max(-limit,angle)),axis:axis).act(prev)
            }
            elbows[i] = bend
        }
        let offset = sqrt(max(0,profile.bone*profile.bone-d*d/4))
        return (start+axis*(d/2)+bend*offset,start+axis*d)
    }

    private func limb(_ root: Matrix, _ key: String, _ start: Vec, _ middle: Vec, _ end: Vec, _ q: Quat, _ arm: Bool) {
        let a = simd_normalize(middle-start), b = simd_normalize(end-middle)
        let upper = Quat(from:-actUp,to:a)
        let lower = arm ? Quat(from:a,to:b)*upper : Quat(from:-actUp,to:b)
        // 肘几乎折回时最短弧会突变。沿上帧的袖缝转向，再逐渐消除扭转。
        func align(_ name: String, _ p: Vec, _ axis: Vec, _ q: Quat) {
            var turn = q
            if arm, let old = joints[name], stepTime > 0 {
                let prior = Quat(root).inverse*Quat(old)
                let parallel = Quat(from:prior.act(-actUp),to:axis)*prior
                let twist = 2*acos(min(1,abs(simd_dot(parallel,q))))
                if twist > 9*stepTime { turn = simd_slerp(parallel,q,9*stepTime/twist) }
            }
            joints[name] = root*actMatrix(p,turn)
        }
        align((arm ? "armU_" : "thigh_")+key,start,a,upper)
        align((arm ? "armF_" : "shin_")+key,middle,b,lower)
        joints[(arm ? "hand_" : "foot_")+key] = root*actMatrix(end,q)
        let bend = acos(max(-1,min(1,simd_dot(a,b))))
        weights[(arm ? "fix_elbow_" : "fix_knee_")+key] = actRamp(0.28,1.66,bend)
    }

    private func paw(_ key: String, _ s: Float, _ v: Four, _ p: SeatPose, _ sit: Float, _ size: Float) {
        func value(_ name: String, _ x: Float) -> Float { actMix(x,p.fingers[name+key] ?? 0,sit) }
        let open = value("spread_",v.y), pinch = value("pinch_",v.z), snap = value("snap_",0), point = value("point_",v.w)
        let thick = actUnit((value("pinchWidth_",size)-ActTransfer.rackScale)/(1-ActTransfer.rackScale))
        let sum = open+pinch+snap+point, gain = 1/max(1,sum)
        let grip = min(value("grip_",v.x),max(0,1-sum))
        weights["grip_"+key] = grip
        weights["spread_"+key] = open*gain
        weights["pinch_"+key] = pinch*gain*(1-thick)
        weights["pinchWidth_"+key] = pinch*gain*thick
        weights["point_"+key] = point*gain
        weights["snap_"+key] = snap*gain
        let hand = joints["hand_"+key]!, elbow = joints["armF_"+key]!
        let palm = hand * Matrix.rotate(profile.palmAngle)
        let scale = profile.palmScale
        joints[s > 0 ? profile.leftPaw : profile.mirrored] = palm * .scale(scale,scale,s*scale)
        // 连接掌根和袖里。急弯时沿弦加宽，避免掌缘露白。
        let heel = actPoint(palm,profile.palmBase)
        let tip = actPoint(elbow,profile.sleeveEnd)
        let axis = tip-heel, n = max(0.0001,simd_length(axis))
        let width = 0.077-0.008*grip+min(0.012,n*0.05)
        let bridge = actMatrix((tip+heel)*0.5,Quat(from:actUp,to:axis/n))
        joints[profile.wristNode+key] = bridge * .scale(width,0.066+n*0.5,width+0.006)
    }
}
