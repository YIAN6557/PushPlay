// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import simd

extension SeatPose {
    private func thrust(_ s: Float, _ energy: Float, _ wave: Float) -> Float {
        let push = max(0,wave)
        return kick * (0.29 + 0.71 * energy) * push * push * (s > 0 ? 1 : 0.8) * variation
    }

    // 两膝错一拍，踢出去时伸直小腿，收回来给鞋跟留出舱盖的厚度。
    func leg(_ s: Float, _ energy: Float, _ phase: Float) ->
        (thigh: Float, spread: Float, swing: Float, drift: Float, toe: Float) {
        let up = s > 0 ? knee : turn, wave = s * cos(phase)
        let thrust = thrust(s,energy,wave)
        let rest = long * (1 - 0.42 * kick) + nap
        let draw = s > 0 ? 0.41 * knee + 0.14 * curl : 0.084 * knee
        let thigh = draw + 0.1 * turn + 0.062 * rear + 0.137 * long + 0.133 * thrust + 0.113 * stretch
        let spread = s * (0.12 * up + 0.134 * forward + 0.171 * rear - 0.103 * pair + 0.094 * curl) + 0.15 * turn
        let swing = 0.519 * thrust + 0.282 * stretch + 0.372 * long + 0.109 * rear + 0.071 * turn
            - 0.28 * energy * rest * (1 + wave) + 0.138 * knee
        let drift = s * (0.101 * up + 0.073 * forward - 0.071 * pair + 0.135 * rear) + 0.306 * turn
        let toe = s * (0.155 * up + 0.091 * rear + 0.141 * thrust) + 0.185 * turn
        return (thigh,spread,swing,drift,toe)
    }

    private var hat: Matrix {
        let t = twistHat
        return actMatrix(Vec(0,0.027 * t,0),actRot(0.032 * t,-0.264 * t,0.054 * t))
    }

    func props(profile: ActorProfile, head: Matrix, handR: Matrix, joints: inout [String:Matrix]) {
        joints["brim"] = twistHat == 0 ? head : head * hat
        if treat > 0.001 {
            let center = profile.treat * (1 + (u < 0.4 ? -0.31 : 0.097) * (1 - treat))
            let cookie = actMatrix(center,actRot(0,0,profile.palmAngle - .pi / 2))
            joints[profile.cookie] = handR * cookie * .scale(treat,treat,treat)
        } else {
            joints[profile.cookie] = nil
        }
    }

    // 手腕相对膝盖、尾尖或头部定位。肘的引导方向独立，留出袖子的空间。
    func paw(_ i: Int, profile: ActorProfile, knee: Vec, hip: Vec, head: Matrix, torso: Quat, kick: Float,
             elbow: inout Vec, wrist: inout Quat, pad: Vec, beat: Float, down: Float) -> Vec {
        let left = i == 0, s: Float = left ? 1 : -1
        // 实测各坐势下裤面到腕骨的高度。屈膝时布褶随脚踢出而压低。
        let k = kick, square = k * k, up = k > 0 ? square : 0
        let push = self.kick > 0 ? thrust(s,motion,s * cos(.pi * beat)) : 0
        var offset: Float
        if left {
            let open = fingers["spread_L"] ?? 0
            offset = profile.lap.x + 0.004 * motion + 0.006 * k - 0.003 * square
            offset += pair * (-0.013 - 0.007 * k + 0.004 * square - 0.002 * motion)
            offset += self.knee * (-0.015 - 0.013 * k - 0.003 * square + 0.002 * motion)
            offset += forward * (0.021 - 0.003 * square) + long * (0.009 - 0.006 * k - 0.004 * motion)
            offset += turn * (0.026 - 0.012 * k - 0.005 * square - 0.003 * motion)
            let raised = min(0.017,0.024 * up) * (1 - max(open,0.68 * nap))
            offset += self.knee * raised - (long + turn) * 0.021 * push
            offset -= open * (0.028 - 0.013 * self.knee + pair * (0.006 - 0.008 * k))
            // 膝盖刚收起时裤褶最高，手掌沿着褶子滑落。
            let fold = 0.016 + 0.011 * pair - 0.017 * (forward + turn) - 0.021 * up
            let slide = actRamp(0.025,0.45,self.knee)
            offset += actArc(self.knee) * actMix(0.018 * forward,fold,slide) + 0.022 * pair * turn
            offset += 0.003 * forward * actPeak(self.knee,0.2,0.3,0.4,0.5) * actRamp(-0.8,-0.95,k)
        } else {
            offset = profile.lap.y + 0.001 * motion - 0.001 * k
            offset += 0.009 * forward + 0.011 * rear - 0.005 * turn
            offset += pair * (-0.008 + 0.004 * k - 0.003 * square)
            let bounce = 0.028 + 0.013 * (self.knee + turn) - 0.022 * forward - 0.025 * long
            let open = fingers["spread_R"] ?? 0
            offset += min(0.021,up * bounce) * (1 - 0.59 * max(nap,open)) + long * (0.007 + 0.019 * push)
            offset -= open * 0.021
        }
        var hand = knee + Vec(0,offset,s * profile.lap.z)
        elbow = left ? Vec(-0.29,-0.49,0.85) : Vec(-0.38,-0.46,-0.74)
        wrist = actRot(0,s * 0.32,-0.56)
        func reach(_ k: Float, _ target: Vec, _ arc: Vec, _ pole: Vec, _ turn: Quat) {
            hand = actMix(hand,target,k) + arc * actArc(k)
            elbow = actMix(elbow,pole,k)
            wrist = simd_slerp(wrist,turn,k)
        }
        let phase = beat + (left ? 0 : 0.5), f = phase - floor(phase)
        let raise = actPeak(f,0.21,0.642,0.642,1)
        if left && rear > 0 {
            let lift = raise * smack * (0.092 + 0.114 * motion)
            // 掌根落在垫面斜坡上。摊开指头后掌底会略抬起。
            let height = pad.y + profile.rear.y + lift - (action == "拍车" ? 0.01 * gain : 0)
            reach(rear,Vec(profile.rear.x,height,profile.rear.z),Vec(0,0.027,0.317),Vec(-0.81,-0.27,0.83),actRot(0,-0.48,-0.186 + 1.7 * lift))
        }
        if drum > 0 {
            // 低头时仍照拍子打鼓，抬爪低一点，挥手从脸颊外侧经过。
            let lift = drum * raise * (left ? 1 : 0.8) * (0.062 + 0.143 * motion) * variation * (1 - 0.67 * down)
            hand += Vec(0.68,1,s * 0.11) * lift
            elbow.x -= 0.14 * drum
            wrist = simd_slerp(wrist,actRot(-0.11 * s,0.25 * s,0.09),min(1,4 * lift))
        }
        if curl > 0 {
            let paw = profile.curl[i]
            let pole = left ? Vec(0.75,-0.3,0.12) : Vec(-0.09,0.55,-1)
            reach(curl,hip + paw,Vec(0,0.126,0),pole,actRot(left ? 0.33 : -0.65,left ? 1.03 : -0.67,-0.57))
        }
        if left && brim > 0 {
            // 在帽檐斜面上取一点，捏牢后手指与帽檐共用同一转轴。
            let cap = head * hat
            let edge = actPoint(cap,profile.brim)
            reach(brim,edge,Vec(0.15,0,0.196),Vec(0.07,-1,0.94),Quat(cap) * actRot(0,.pi / 2 + 0.11,0.55))
        }
        if !left && reachBag > 0 {
            let grab = actRot(-0.055,0.099,0.56 + 0.445 * bite)
            let pocket = hip + torso.act(profile.pocket)
            let mouth = actPoint(head,profile.mouth) - grab.act(profile.treat)
            let target = actMix(pocket,mouth,bite) + Vec(0.099,0,-0.201) * actArc(bite)
            reach(reachBag,target,Vec(0,0.078,0),Vec(0.16,-0.54,-1),grab)
        }
        if stretch > 0 {
            let target = hip + Vec(-0.11,0.941 + 0.074 * s,s * 1.047)
            reach(stretch,target,Vec(0,0,s * 0.24),Vec(-0.25,-1,0.52 * s),actRot(-0.17 * s,0.67 * s,0.99))
        }
        if !left && wave > 0 {
            let wag = sin(.pi * (u - 0.4) * 13)
            let target = hip + Vec(0.286 - 0.176 * rear,0.79 + 0.052 * wag,-0.843 + 0.048 * wag + rear * 0.053 - 0.15 * down)
            reach(wave,target,Vec(0.121,-0.074*down,-0.16*down),Vec(0.031,-1,-0.75),actRot(0.44,-0.624,1.54 + 0.327 * wag))
        }
        if left && point > 0 {
            reach(point,hip + Vec(0.344,0.104,0.946),Vec(0,0.178,0),Vec(-0.49,-0.18,0.74),actRot(0.061,-1.29,-0.817))
        }
        if !left && listen > 0 {
            let target = actPoint(head,profile.earphone)
            reach(listen,target,Vec(0.143,0,-0.253),Vec(0.084,-1,-1.025),actRot(-0.18,0,2.53))
        }
        if left && flick > 0 {
            let snap = actRamp(0.43,0.952,f) + actRamp(0.19,0,f)
            let target = hip + Vec(0.412,0.635 + 0.112 * snap,0.779 + 0.073 * snap)
            reach(flick,target,Vec(0,0,0.111),Vec(-0.18,-1,0.79),actRot(-0.44,1.15,0.64 + 0.51 * snap))
        }
        return hand
    }
}
