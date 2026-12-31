// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import simd

// 以胯为原点，局部 x 朝前、z 向左。肩和髋始终用原骨长解到爪、鞋的落点。
struct DizzyPose {
    let t, weight, hit, pat, hat, tug, twitch: Float
    let at: Vec, angle, height, shift, lean, roll, twist: Float
    let head: Quat
    let seat, cap: Float

    init(_ state: ActDizzy, _ landing: Vec) {
        let t = state.time!
        self.t = t
        weight = state.weight
        func ramp(_ a: Float, _ b: Float) -> Float { actRamp(a,b,t) }
        func beat(_ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Float { actPeak(t,a,b,c,d) }
        let fall = actUnit((t-1.64)/(ActDizzy.impact-1.64))
        let out = ramp(1.28,2.21), side = ramp(1.41,2.2)
        let elapsed = max(0,t-ActDizzy.impact)
        let shock = sin(elapsed*25)*exp(-elapsed*7.8)
        hit = shock
        let rise = ramp(3.32,3.89)
        let clap = beat(3.94,4.08,4.11,4.22)+beat(4.2,4.33,4.36,4.49)
        pat = clap
        let grip = beat(4.41,4.69,4.99,5.18)
        hat = grip
        let pull = beat(5.07,5.27,5.44,5.57)
        tug = pull
        let look = beat(5.39,5.58,5.75,5.98)
        let shake = beat(2.73,2.83,3.02,3.19)*sin(39*(t-2.78))
        twitch = shake
        let whirl = 8.5*t, wave = ramp(0,0.97)*(1-ramp(1.09,1.38))
        let miss = beat(1.05,1.39,1.57,1.92)
        let tumble = beat(1.58,1.89,1.95,2.22)
        let squat = beat(3.04,3.38,3.51,3.93)
        let gather = beat(3.03,3.23,3.32,3.55)
        let adjust = beat(5.25,5.43,5.45,5.63)
        let x = actMix(landing.x,-1.41,side)-0.08*shock
        let z = actMix(landing.z,2.14,out)+0.14*beat(1.31,1.69,1.76,2.18)
        at = Vec(x,0,z)
        angle = 1.51 - 0.17*out - 0.29*beat(1.32,2.06,3.1,3.72)
        let up = 0.082*beat(1.4,1.64,1.64,1.94)
        // 摇到一侧时，身体绕垫边支起。脱离垫子后按重力加速。
        let support = 0.048*beat(0.67,0.9,0.94,1.12)+0.098*beat(1.12,1.36,1.44,1.61)
        let y = actMix(landing.y,0.302,fall*fall)+up+support
        let lift = actMix(y,0.908,rise)+0.05*beat(3.59,3.88,3.88,4.05)
        height = lift+0.074*exp(-elapsed*6.4)*abs(sin(elapsed*21))*ramp(2.18,2.28)
            - 0.113*clap-0.082*adjust-0.033*look
        shift = 0.058*sin(whirl-0.72)*wave+0.116*miss-0.062*tumble-0.038*grip+0.045*look
        lean = 0.044+0.18*cos(whirl)*wave-0.225*miss+0.31*tumble-0.39*shock
            + 0.071*beat(2.19,2.35,2.86,3.11)-0.48*squat-0.36*clap-0.16*adjust-0.082*rise
        roll = (0.13+0.29*wave)*sin(whirl)*beat(0,0.16,1.01,1.39)
            + 0.71*miss-0.52*tumble+0.16*shock+0.058*shake-0.22*gather+0.141*grip-0.16*look
        twist = 0.12*cos(whirl)*wave-0.17*miss+0.26*tumble-0.09*clap+0.14*look
        let tip = 0.61*roll+0.23*sin(whirl-0.82)*wave+0.082*shake+0.18*grip-0.18*look
        let turn = 0.176+0.31*sin(whirl-1.51)*wave-0.38*miss-0.31*tumble-0.23*grip
            + 0.59*shake-0.16*clap-0.22*look
        let chin = 0.18+0.22*cos(whirl-0.77)*wave-0.19*miss+0.23*tumble-0.36*shock
            - 0.25*squat-0.174*clap-0.126*grip-0.17*adjust+0.056*look
        head = actRot(tip,turn,chin)
        seat = 1-rise
        cap = (0.55*ramp(0,1.22)+0.45*ramp(1.38,2.32))*(1-ramp(4.7,4.93))
            - 0.17*beat(4.8,4.96,4.97,5.1)
    }

    var brim: Matrix {
        actMatrix(Vec(0,0.035*cap,0),actRot(0.117*cap,-0.32*cap,0.054*cap))
    }
    var name: String {
        if t < 1.2 { return "眼冒金星" }
        if t < ActDizzy.impact { return "失去平衡" }
        if t < 3.15 { return "甩头" }
        if t < 3.92 { return "撑地起身" }
        if t < 4.45 { return "拍裤子" }
        if t < 5.08 { return "扶正帽子" }
        if t < 5.56 { return "拉衣摆" }
        return "回望"
    }

    func leg(_ i: Int, _ profile: ActorProfile, _ hip: Vec) -> (Vec,Float,Float) {
        let s: Float = i == 0 ? 1 : -1
        let draw = actRamp(3.04+0.07*s,3.54+0.055*s,t)
        let up = actRamp(1.1,2.01,t)
        let kick = actPeak(t,1.25,1.76,1.98,2.29)*(1+0.3*s)
        let pitch = actMix(0.09,0.83,up)*(1-draw)+0.14*kick
        let yaw = s*(0.31-0.25*draw)
        let plant = ActFoot(sole:Vec(-0.155*s,0,0.195*s),pitch:0,yaw:yaw)
        var target = plant.ankle(i,profile)
        // 量过两只厚底鞋在 0.83 弧度时的后跟高度。
        let seated = Vec(0.756,i == 0 ? 0.255 : 0.188,0.426*s)
        target = actMix(seated,target,draw)
        target.y += 0.104*actArc(draw)+0.0024
        let relax = actRamp(1.87,2.18,t)
        let flying = hip+Vec(0.645+0.081*up,-0.334+0.34*up+0.25*kick,s*(0.345+0.08*kick))
        return (actMix(flying,target+Vec(0,0.125*abs(hit),0),relax),pitch,yaw)
    }

    func hand(_ i: Int, _ profile: ActorProfile, _ hip: Vec, _ head: Matrix, _ torso: Quat,
              _ goal: inout Vec, _ pole: inout Vec, _ wrist: inout Quat) -> (Float,Float) {
        let s: Float = i == 0 ? 1 : -1
        let phase = t+0.049*s
        let grab = actPeak(phase,0.82,1.34,1.58,1.98)
        let flail = actPeak(phase,1.49,1.91,2.02,2.38)
        let push = actPeak(phase,2.06,2.36,3.4,3.86)
        let wave = sin(t*8.5-0.95*s)
        var target = hip+Vec(0.395,0.31+0.14*wave,s*(0.63+0.09*wave))
        var bend = Vec(-0.42,-0.74,s)
        var turn = actRot(0,s*0.4,0.14)
        func reach(_ k: Float, _ pos: Vec, _ dir: Vec, _ q: Quat) {
            target = actMix(target,pos,k)
            bend = actMix(bend,dir,k)
            turn = simd_slerp(turn,q,k)
        }
        let scramble = sin(25*phase)*actPeak(t,1.03,1.27,1.41,1.54)
        reach(grab,hip+Vec(0.42+0.19*scramble,0.79-0.22*s+0.16*scramble,s*1.08),
              Vec(-0.26,-1,s*0.41),actRot(-0.22*s,0.71*s,0.95+0.44*scramble))
        reach(flail,hip+Vec(0.16,1.15+0.16*s,s*0.899),Vec(0,-1,s),actRot(0,0.77*s,1.27))
        reach(push,Vec(0.19,0.062,s*0.539),Vec(-0.84,0.05,s*0.41),actRot(0,0.21*s,-0.52))
        let loose = actRamp(3.36,3.86,t)
        let cuff = hip+Vec(0.13,-0.023,s*0.644)
        reach(loose,cuff,Vec(-0.68,-0.73,s*0.47),actRot(0,0,-1.08))
        let clean = actPeak(t,3.78,3.96,4.4,4.54)
        reach(clean,hip+Vec(0.391,0.404-0.593*pat,s*(0.731-0.338*pat)),
              Vec(-0.32,-0.74,s),actRot(0.23*s,0.3*s,-0.62-0.59*pat))
        if i == 0 {
            let cap = head*brim
            let edge = actPoint(cap,profile.brim)+Vec(0.18,0,0.21)*actArc(hat)
            reach(hat,edge,Vec(0.07,-1,0.94),Quat(cap)*actRot(0,.pi/2+0.11,0.55))
        }
        let pull = actRamp(5.26,5.44,t)
        let hem = hip+torso.act(Vec(0.385+0.12*pull,0.171-0.351*pull,s*(0.376+0.073*pull)))
        reach(tug,hem,Vec(-0.12,-0.43,s),actRot(0,1.08*s,-0.72))
        let shrug = actPeak(t,5.4,5.59,5.65,5.88)
        reach(shrug,hip+Vec(0.27,0.214,s*0.812),Vec(-0.55,-1,s),actRot(0.18*s,0.76*s,0.15))
        goal = actMix(goal,target,weight)
        pole = actMix(pole,bend,weight)
        wrist = simd_slerp(wrist,turn,weight)
        return (max(grab,flail,clean,push),max(i == 0 ? hat : 0,tug))
    }
}
