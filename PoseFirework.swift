// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import simd

// 手上的东西。鞭炮落地以后归舞台画在地上，这里只管还拿着的时候。
struct ActProps: Equatable {
    var barrel: Matrix?, planted = false
    var incense: Matrix?, glow: Float = 0
}

// 局部 x 朝前、z 向左。鞭炮在右侧时左右对调，写法都按鞭炮在左。
struct FireworkPose {
    let t, grip, look, m: Float
    let plan: ActFirework.Plan
    let root: Matrix
    let squat, air, shift, lunge, shrug, cap, flat, tuck, whip, run, perk: Float
    let torso, tip, head: Quat
    let body: Float
    private(set) var face = [String:Float](), iris = SIMD2<Float>.zero
    private let dig, push, show, carry, kneel, pat, fetch, reach, poke, flinch, startle, ears, loosen, cheer: Float
    private let gap: Float

    // 手腕在筒身中段的外侧。掌心贴筒，四指横着拢住。
    private static let hold = Vec(0.265,0.4,0)
    static let grasp = actRot(0,.pi/2,.pi/2)
    static let set: Float = 0.32, release: Float = 0.6
    // 手腕到香头的长度。
    static let stick: Float = 0.66*1.12-0.1

    init(_ state: ActFirework, _ at: Vec, _ angle: Float, _ profile: ActorProfile) {
        let clock = state.time!, t = state.halt ?? clock, p = state.plan
        self.t = t
        plan = p
        grip = state.grip
        look = max(state.grip,state.notice)
        let m = p.mirror
        self.m = m
        root = actMatrix(at,Quat(angle:-angle,axis:actUp))
        func ramp(_ a: Float, _ b: Float) -> Float { actRamp(a,b,t) }
        func beat(_ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Float { actPeak(t,a,b,c,d) }
        let P = p.pocket, Tr = p.trot, Ar = p.arrive, In = p.incense, Tp = p.tap, Lt = p.lit
        let Fl = p.flee, Cv = p.cover, Pp = p.pop, J = p.joy
        let first = Pp+1.17, fifth = Pp+3.53

        let dig = beat(P+0.08,P+0.3,P+0.8,P+0.98)
        let push = beat(P+0.3,P+0.41,P+0.45,P+0.57)+beat(P+0.56,P+0.67,P+0.71,P+0.83)
        let feel = beat(P+0.46,P+0.58,P+0.72,P+0.82)
        let found = beat(P+0.74,P+0.84,P+1,P+1.16)
        let show = beat(P+0.9,P+1.12,Tr-0.06,Tr+0.2)
        let carry = ramp(Tr-0.06,Tr+0.2)*(1-ramp(Ar-0.02,Ar+0.26))
        let travel = beat(Tr,Tr+0.2,Ar-0.25,Ar)+beat(Fl,Fl+0.15,Cv-0.25,Cv)
        let kneel = beat(Ar-0.1,Ar+0.3,Ar+0.58,Ar+0.95)
        let pat = beat(Ar+0.4,Ar+0.47,Ar+0.5,Ar+0.58)
        let fetch = beat(Ar+0.76,Ar+0.98,Ar+1.06,Ar+1.23)
        let reach = ramp(In-0.03,In+0.36)*(1-ramp(Lt+0.02,Lt+0.2))
        let poke1 = beat(Tp-0.13,Tp,Tp+0.1,Tp+0.2), poke2 = beat(Lt-0.32,Lt-0.15,Lt+0.02,Lt+0.1)
        let flinch = beat(Tp+0.08,Tp+0.19,Tp+0.3,Tp+0.5)
        let wonder = beat(Tp+0.32,Tp+0.5,Tp+0.64,Tp+0.78)
        let startle = beat(Lt,Lt+0.07,Lt+0.22,Lt+0.44)
        let hop = t > Lt+0.04 ? actArc(actUnit((clock-Lt-0.04)/0.25)) : 0
        let span = Cv-Fl
        let run = ramp(Fl,Fl+0.15)*(1-ramp(Cv-0.24,Cv-0.02))
        let glance = beat(Fl+0.22*span,Fl+0.4*span,Fl+0.56*span,Fl+0.76*span)
        let ears = ramp(Cv-0.1,Cv+0.24)*(1-ramp(J+0.03,J+0.3))
        let cower = ramp(Cv-0.06,Cv+0.24)*(1-ramp(first-0.5,first+0.45))
        var jolt: Float = 0
        for pop in [Pp,Pp+0.235] where t > pop { jolt += sin(34*(t-pop))*exp(-8*(t-pop)) }
        let shut = beat(Pp-0.05,Pp+0.02,Pp+0.36,Pp+0.56)
        let awe = ramp(first-0.45,first+0.4)*(1-ramp(J+0.08,J+0.34))
        let gape = ramp(first,fifth)
        let loosen = ramp(first+0.2,fifth)
        let wind = beat(J+0.2,J+0.4,J+0.46,J+0.56)
        let fly = t > J+0.48 ? actArc(actUnit((clock-J-0.48)/0.44)) : 0
        let land = beat(J+0.9,J+0.95,J+0.99,J+1.14)
        let cheer = beat(J+0.3,J+0.52,J+0.88,J+1.08)
        self.dig = dig; self.push = push; self.show = show; self.carry = carry; self.kneel = kneel; self.pat = pat
        self.fetch = fetch; self.reach = reach; poke = max(poke1,poke2); self.flinch = flinch; self.startle = startle
        self.ears = ears; self.loosen = loosen; self.cheer = cheer; self.run = run
        gap = 0.3*(1-poke1)*(1-poke2)+0.15*flinch-0.06*wonder

        // 包挂在一侧。朝那边蹲时少蹲一点，包不压进地面。
        squat = 0.05*dig+0.06*push+(m < 0 ? 0.36 : 0.41)*kneel+0.09*reach+0.05*poke2+0.2*cower+0.045*jolt*ears
            + 0.3*wind+0.19*land-0.03*found
        air = 0.17*hop+0.75*fly
        shift = m*(0.035*dig+0.1*kneel-0.1*reach+0.2*max(poke1,poke2)+0.03*wonder)
        lunge = 0.05*kneel-0.06*startle
        shrug = 0.05*reach+0.07*cower+0.045*shut+0.03*flinch-0.02*awe*gape
        cap = ears*(1-0.75*loosen)
        flat = max(startle,0.75*reach*(1-wonder),ears*(1-awe),0.6*run)
        tuck = max(0.7*cower,0.5*reach)
        whip = startle+cheer+0.6*run
        // 起跑转身时尾巴翘起来，不扫到车。
        perk = min(1,ramp(Tr-0.2,Tr+0.06)*(1-ramp(Tr+0.5,Tr+0.82))+ramp(Fl-0.08,Fl+0.1)*(1-ramp(Fl+0.6,Fl+0.85))
                     + ramp(Cv-0.4,Cv-0.2)*(1-ramp(Cv+0.12,Cv+0.4)))
        let rock = beat(P+0.3,P+0.41,P+0.45,P+0.57)-beat(P+0.56,P+0.67,P+0.71,P+0.83)
        let roll = m*(0.13*dig+0.08*rock-0.07*show+0.21*kneel-0.4*reach*(1-0.3*wonder)+0.28*max(poke1,poke2)
                      + 0.1*startle)
        let twist = m*(0.16*dig+0.13*rock
                       - 0.36*kneel-0.1*reach-0.3*startle)
        let lean = -0.07-0.12*dig+0.1*found+0.05*show-0.5*kneel+0.1*reach-0.05*poke2+0.22*startle
            - 0.23*cower-0.05*jolt*ears+0.15*awe*gape-0.27*wind+0.2*fly-0.16*land
        torso = actRot(roll,twist,lean)
        tip = actRot(0,0,-0.2*run-0.06*carry*travel)
        body = 1-0.72*min(1,travel)

        // 头的侧歪、右转和抬起。后面的动作盖住前面的。
        var h = Vec.zero
        func to(_ k: Float, _ tilt: Float, _ yaw: Float, _ pitch: Float) { h = actMix(h,Vec(tilt,yaw,pitch),k) }
        let local = Quat(angle:angle,axis:actUp)
        func aim(_ target: Vec, _ gain: Float = 1) -> (Float,Float) {
            let d = local.act(target-at-Vec(0,2.15,0))
            return (simd_clamp(-atan2(d.z,max(0.2,d.x)),-1.05,1.05),
                    simd_clamp(gain*atan2(d.y,hypot(d.x,d.z)),-0.62,0.7))
        }
        to(state.notice,0.1,0.34,-0.4)
        to(dig,m*0.12,-m*0.3,-0.42)
        to(feel,-m*0.3,m*0.3,0.28)
        to(max(found,show),m*0.14,-m*0.46,-0.02)
        to(carry,0,0,-0.06-0.2*ramp(Ar-0.4,Ar-0.05))
        let down = aim(p.ground+Vec(0,0.5,0))
        to(kneel,m*0.08,down.0,down.1)
        to(fetch,0,-m*0.18,-0.36)
        to(reach,-m*0.22,m*0.6,-0.08)
        to(flinch,-m*0.26,m*0.72,-0.16)
        to(wonder,m*0.13,-m*0.46,-0.2)
        to(poke2,-m*0.24,m*0.52,-0.1)
        to(startle,0,-m*0.6,0.1)
        to(run,0,0,0.02)
        to(glance,-m*0.16,-m*1.02,-0.04)
        to(ramp(Cv-0.1,Cv+0.2)*(1-awe),m*0.1,m*0.14,-0.2-0.07*shut-0.05*jolt)
        if awe > 0 {
            // 烟花在车后上方。按屏幕上的方位抬头，不让它背过身去。
            var point = p.tip
            for (i,shell) in p.shells.enumerated() {
                let rise = t-Lt-shell.burst
                let u = actUnit((t-Lt-shell.launch)/(shell.burst-shell.launch))
                let now = actMix(p.tip,shell.at,u*(2-u))
                point = actMix(point,now,i == 0 ? 1 : actRamp(-0.3,0.06,rise))
            }
            point.z = at.z+2.6
            let up = aim(point,0.82)
            to(awe,0.04*sin(2.3*t),up.0,up.1)
        }
        to(max(wind,land),0,0,-0.1)
        to(cheer,0,0.12,0.36)
        head = actRot(h.x,h.y,profile.chin+h.z)

        // 表情按鞭炮在左写，最后再对调左右。
        var f = [String:Float]()
        func add(_ key: String, _ value: Float) { f[key] = max(f[key] ?? 0,value) }
        add("smile",0.3*(1-dig)*(1-reach)*(1-max(run,startle))*(1-ears*(1-awe))+0.6*show+0.3*carry+0.35*gape*awe+cheer)
        add("wide",max(0.75*state.notice,0.8*found,0.25*show,startle,0.8*run,awe*(0.25+0.4*gape))*(1-cheer))
        add("brow_up",max(0.8*state.notice,0.9*found,startle,0.7*run,0.7*awe,0.5*cheer))
        add("mouth_open",max(0.35*state.notice,0.5*found,0.25*show,0.12*reach,0.9*startle,0.7*run,
                             awe*(0.15+0.72*gape),0.78*cheer))
        add("brow_down",max(0.5*dig*(1-feel),0.35*kneel,0.75*reach*(1-wonder),0.6*ears*(1-awe)))
        add("brow_L_up",max(0.7*feel,0.85*wonder))
        add("smirk",0.7*feel)
        add("squint",max(0.4*dig*(1-feel),0.35*kneel,0.8*reach*(1-wonder),0.7*ears*(1-awe),0.5*cheer))
        add("frown",max(0.3*dig,0.5*reach,0.5*ears*(1-awe))*(1-found))
        add("nose_wrinkle",max(0.4*pat,0.7*reach*(1-wonder),0.5*ears*(1-awe)))
        add("cheek_up",max(0.6*show,0.5*reach,cheer,0.4*gape*awe))
        add("ear_L",max(found,wonder,0.6*awe))
        add("ear_R",max(found,0.6*awe))
        // 点火时闭上靠近鞭炮的那只眼，捂耳朵时留它偷看。
        add("blink_L",max(reach*(1-wonder)*(1-poke2*0.4),flinch,shut))
        add("blink_R",max(flinch,shut,ears*(1-awe)*(1-ramp(first-0.7,first-0.3))))
        if m < 0 {
            for (a,b) in [("blink_L","blink_R"),("ear_L","ear_R")] { (f[a],f[b]) = (f[b],f[a]) }
            f["brow_R_up"] = f.removeValue(forKey:"brow_L_up")
        }
        face = f
        let peek = max(reach*(1-wonder),ears*(1-awe))
        iris = SIMD2(-m*(0.2*peek+0.12*wonder+0.1*glance+0.16*show*(1-carry)-0.14*feel),0.1*feel-0.08*dig*(1-feel)+0.07*awe-0.06*kneel)
    }

    var name: String {
        let p = plan
        if t < ActFirework.hop { return "看见新车" }
        if t < p.pocket { return p.seat ? "跳下车" : "离开车把" }
        if t < p.trot { return "掏鞭炮" }
        if t < p.arrive { return "小跑" }
        if t < p.arrive+0.62 { return "放稳" }
        if t < p.incense { return "掏香" }
        if t < p.lit { return "点火" }
        if t < p.flee { return "吓一跳" }
        if t < p.cover { return "跑回去" }
        if t < p.pop+1.17 { return "捂耳朵" }
        if t < p.joy { return "看烟花" }
        return "欢呼"
    }

    // 筒在手里时的朝向。手腕绕着筒身的方位角和筒自己的转角分开，落地那一刻筒身转正。
    private var azimuth: Float {
        m*actMix(-2.5,-4.05,actRamp(plan.arrive-0.02,plan.arrive+Self.set,t))
    }
    private var lean: Quat {
        let k = show*(1-carry)
        return actRot(-m*0.2*k,0,0.12*k-0.1*carry*(1-kneel))
    }
    private var size: Float {
        let u = t-plan.pocket
        return actMix(0.3,1,actRamp(0.8,0.98,u))+0.1*actPeak(u,0.9,0.99,1,1.1)
    }
    private func wrist(_ base: Vec) -> Vec {
        base+(lean*Quat(angle:azimuth,axis:actUp)).act(Self.hold*plan.scale)
    }

    func hand(_ i: Int, _ profile: ActorProfile, _ hip: Vec, _ head: Matrix, _ torso: Quat,
              _ goal: inout Vec, _ pole: inout Vec, _ wrist: inout Quat) -> (weight: Float, grip: Float, spread: Float, pinch: Float) {
        let near = i == plan.near, s: Float = i == 0 ? 1 : -1
        let local = root.inverse
        func chest(_ x: Float, _ y: Float, _ z: Float) -> Vec { hip+torso.act(Vec(x,y,s*z)) }
        func side(_ q: Quat) -> Quat { s > 0 ? q : Quat(ix:-q.imag.x,iy:-q.imag.y,iz:q.imag.z,r:q.real) }
        // 每一步盖住前一步，等它完全接手才算换完。中途不退回平时的姿势，手不会抽一下。
        var target = chest(0.4,0.3,0.5), bend = Vec(-0.5,-0.7,s), turn = side(actRot(0,0.4,0.3))
        var fist: Float = 0, open: Float = 0.2, pinch: Float = 0
        func move(_ k: Float, _ pos: Vec, _ dir: Vec, _ q: Quat, _ fingers: (Float,Float,Float) = (0,0,0)) {
            guard k > 0 else { return }
            target = actMix(target,pos,k)
            bend = actMix(bend,dir,k)
            turn = simd_slerp(turn,q,k)
            fist = actMix(fist,fingers.0,k); open = actMix(open,fingers.1,k); pinch = actMix(pinch,fingers.2,k)
        }
        func on(_ a: Float, _ b: Float) -> Float { actRamp(a,b,t) }
        let P = plan.pocket, Tr = plan.trot, Ar = plan.arrive, In = plan.incense, Lt = plan.lit
        let Cv = plan.cover, J = plan.joy
        let busy = on(In-0.03,In+0.36)*(1-on(Lt+0.22,Lt+0.44))
        var weight: Float
        if near {
            weight = on(P+0.08,P+0.3)*(1-on(Lt+0.22,Lt+0.44))
            let inside = chest(0.27,0.26,0.08)+torso.act(Vec(0,-0.04,-s*0.1))*push
            let pouch = actMix(chest(0.5,0.3,0.42),inside,on(P+0.18,P+0.32)*(1-on(P+0.82,P+0.96)))
            move(on(P+0.08,P+0.3),pouch,Vec(-0.5,-0.25,s),side(actRot(0.5,-1.2,-0.3)),(0.3,0,0))
            let held = lean*Quat(angle:azimuth,axis:actUp)*side(Self.grasp)
            move(on(P+0.9,P+1.12),chest(0.5,0.62+0.03*sin(9*(t-P)),1.02),Vec(-0.3,-1,s*0.6),held,(0.35,0.4,0))
            move(on(Tr-0.06,Tr+0.2),chest(0.5,0.5,0.4),Vec(-0.4,-0.6,s),held,(0.35,0.4,0))
            // 落地前手跟着筒走。松手后在筒口按一下，再抽回来。
            let down = on(Ar-0.02,Ar+Self.set)
            let base = actPoint(local,plan.ground)
            move(down,self.wrist(base)+Vec(0,0.34*actArc(down)*on(Ar+0.2,Ar),0),Vec(-0.5,0.2,s),held,(0.35,0.4,0))
            let top = base+Vec(0,(0.9-0.05*pat)*plan.scale,0)
            move(on(Ar+0.34,Ar+0.42),top,Vec(-0.5,0.3,s),side(actRot(0,0.2,1.2)),(0,0.7,0))
            let again = actMix(chest(0.5,0.3,0.42),chest(0.27,0.26,0.08),on(Ar+0.88,Ar+1)*(1-on(Ar+1.06,Ar+1.18)))
            move(on(Ar+0.56,Ar+0.92),again,Vec(-0.5,-0.25,s),side(actRot(0.5,-1.2,-0.3)),(0.3,0,0))
            if busy > 0 {
                // 肩、手、香排成一条线，香头对着引线。
                let shoulder = hip+torso.act(Vec(profile.shoulder.x,profile.shoulder.y,s*profile.shoulder.z))
                let fuse = actPoint(local,plan.tip)
                let line = simd_normalize(fuse-shoulder)
                let end = fuse-line*gap+Vec(0,0.1*gap/0.3,0)
                let dir = simd_normalize(end-shoulder+Vec(0,0.1,0))
                move(on(In-0.03,In+0.36),end-dir*Self.stick*plan.scale,Vec(-0.2,-1,s*0.3),Quat(from:-actUp,to:dir),(0,0,1))
            }
            move(on(Lt,Lt+0.1),chest(0.05,1.22,0.9),Vec(-0.3,-1,s),side(actRot(0,0.6,2.4)),(0,1,0))
        } else {
            // 远的那只手蹲下时扶膝盖，点火时挡在脸旁。
            weight = max(0.85*kneel,busy)
            move(1,chest(0.42,0.12,0.42),Vec(-0.4,-0.3,s),side(actRot(0,0.3,0.5)),(0,0.3,0))
            if busy > 0 {
                let shield = actPoint(head,Vec(0.2,0.14,s*0.8))
                move(t < In-0.03 ? 0 : 1,shield,Vec(-0.2,-0.6,s),Quat(head)*side(actRot(-0.2,0.5,2.6)),(0,0.6,0))
            }
            move(on(Lt,Lt+0.1),chest(0.05,1.18,0.86),Vec(-0.3,-1,s),side(actRot(0,0.6,2.4)),(0,1,0))
        }
        // 跑回去的路上两手照常摆，到了才捂耳朵。
        if t >= Cv-0.2 {
            let ear = actPoint(head,Vec(0.1,0.15,s*0.71)+Vec(0.07,-0.13,s*0.25)*loosen)
            let cover = Quat(head)*side(actRot(-0.3,0.2,2.75)*Quat(angle:1.2,axis:actUp))
            weight = on(Cv-0.1,Cv+0.24)*(1-on(J+0.88,J+1.08))
            move(1,ear,Vec(-0.15,0.1,s),cover,(0,0.5*loosen+0.2,0))
            move(on(J+0.3,J+0.52),chest(0.05,1.3,0.95),Vec(-0.2,-0.3,s),side(actRot(0,0.4,2.9)),(0,1,0))
        }
        let k = weight*grip
        goal = actMix(goal,target,k)
        pole = actMix(pole,bend,k)
        wrist = simd_slerp(wrist,turn,k)
        return (k,fist,open,pinch)
    }

    // 筒和香都从解算后的手腕出发，够不到时也不会离手。
    func props(_ joints: [String:Matrix]) -> ActProps {
        var out = ActProps()
        guard let hand = joints["hand_"+ActRig.sides[plan.near]] else { return out }
        let P = plan.pocket, Ar = plan.arrive, k = plan.scale, s = -plan.side
        out.planted = t >= Ar+Self.set
        if t >= P+0.8 && !out.planted && grip > 0 {
            let frame = Quat(root)*lean, n = size*k
            let at = actPoint(hand)-(frame*Quat(angle:azimuth,axis:actUp)).act(Self.hold*n)
            // 举起来时引线朝外，蹲下时转回烟花约定的方向。
            let spin = actMix(m*0.5,plan.spotAngle,actRamp(Ar-0.02,Ar+Self.set-0.04,t))
            out.barrel = actMatrix(at,frame*Quat(angle:spin,axis:actUp)) * .scale(n*s,n,n*s)
        }
        let In = plan.incense, Lt = plan.lit
        let shown = actRamp(In-0.14,In,t)*(1-actRamp(Lt+0.06,Lt+0.3,t))*grip
        if shown > 0 {
            let dir = Quat(hand).act(-actUp)
            let n = k*actMix(0.4,1,actRamp(In-0.14,In+0.04,t))
            // 桌面上只有两三个像素粗，比摆在地上演示时略粗一点。
            out.incense = actMatrix(actPoint(hand)-dir*0.1*n,Quat(from:actUp,to:dir)) * .scale(1.5*n,1.12*n,1.5*n)
            out.glow = shown
        }
        return out
    }
}
