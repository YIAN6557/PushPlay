// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import simd

// 以第二次碰到引线为零秒。位置、半径和灯光都在车架坐标里。
struct Firework {
    struct Light {
        var position, color: Vec
        var intensity: Float
    }

    struct Sample {
        let show: Firework
        let time, fuse, opacity: Float
        var barrel, incense: Matrix?
        var incenseOpacity: Float
        var light: Light { show.light(self) }
        var tip: Vec? { barrel.map { actPoint($0,FireworkProps.tip(fuse)) } }
    }

    struct Shell {
        let launch, burst, radius: Float
        let center, color: Vec
        let seed: UInt64
        let willow: Bool

        // 发射后先快后慢，最后留一小段熄火滑行。
        func path(_ start: Vec, _ u: Float) -> Vec {
            let x = u*(0.36+u*(2.28-1.64*u)), y = u*(2-u)
            return start+(center-start)*Vec(x,y,x)
        }
    }

    static let gold = Vec(1,0.61,0.10), red = Vec(1,0.105,0.043)
    static let white = Vec(1,0.965,0.81), jade = Vec(0.15,0.92,0.70)
    let ground: Vec, width, height, side, fuseDuration, scale, margin: Float
    let seed: UInt64, shells: [Shell], planted: Matrix
    var duration: Float { fuseDuration+6.30 }
    var pops: (Float,Float) { (fuseDuration,fuseDuration+0.235) }

    // 视图已包含车和可用留白时，自动选择宽的一侧。地面点下方要留出底托的透视投影。
    init?(ground: Vec, in view: View, seed: UInt64, fuseDuration: Float = 1.2) {
        let p = view.project(Four(ground,1)), unit = view.camera.w
        let left = (p.x-3)/unit, right = (Float(view.width)-p.x-3)/unit
        let room = max(left,right), height = min(9,(p.y-3)/unit)
        let back = min(1,left,right,height/3,room/5)
        guard back > 0.08, height > 0.15, Float(view.height)-p.y > 0.11*unit else { return nil }
        let width = min(12,room+back)
        self.init(ground:ground,width:width,height:height,side:right >= left ? 1 : -1,
                  seed:seed,fuseDuration:fuseDuration,backRoom:back)
    }

    init(ground: Vec, width: Float, height: Float, side: Float, seed: UInt64,
         fuseDuration: Float = 1.2, backRoom: Float = 1) {
        let w = max(0.01,width), h = max(0.01,height), s: Float = side < 0 ? -1 : 1
        self.ground = ground
        self.width = w
        self.height = h
        self.side = s
        self.seed = seed
        let fuse = max(0.05,fuseDuration)
        self.fuseDuration = fuse
        let pad = min(max(0.01,backRoom),1,w/6,h/3)
        let k = min(1,w/3,h/2.35,pad/0.52)
        scale = k
        margin = pad
        planted = actMatrix(ground)*Matrix.scale(k*s,k,k*s)
        let r = min(w/12,h/9)
        // 正负两个方向共用落点、起飞和爆开时刻。矮窗口保持花冠为圆。
        func shell(_ i: Int,_ start: Float,_ end: Float,_ x: Float,_ y: Float,_ radius: Float,_ color: Vec) -> Shell {
            let cx = (x+1)*(w/12)-pad
            let cy = min(h*0.73,max(y*h/9,1.20*k+radius*r))
            return Shell(launch:fuse+start,burst:fuse+end,radius:radius*r,
                         center:ground+Vec(cx*s,cy,0),color:color,
                         seed:seed &+ UInt64(i) &* 293831,willow:i == 5)
        }
        shells = [
            shell(0,0.48,1.17,2.08,5.78,2.14,Self.red),
            shell(1,1.01,1.87,6.85,6.17,2.28,Self.gold),
            shell(2,1.72,2.46,4.18,6.73,2.02,Self.red),
            shell(3,2.09,3.02,8.51,5.77,1.96,Self.gold),
            shell(4,2.86,3.53,1.29,5.40,1.86,Self.red),
            shell(5,3.39,4.27,5.37,6.31,3.06,Self.gold)
        ]
    }

    // 默认演练两次点火。接表演时可逐帧改用手上的矩阵，nil 隐藏。
    func sample(time: Float, stop: Float? = nil) -> Sample? {
        let t = min(time,stop ?? time)
        let alpha = actRamp(duration,duration-0.38,time)*actRamp(0.26,0,time-(stop ?? time))
        guard time.isFinite, alpha > 0 else { return nil }
        let tap = actPeak(t,-0.58,-0.40,-0.37,-0.235)+actPeak(t,-0.19,-0.015,0.018,0.21)
        let lift = 1-tap
        let tip = FireworkProps.tip(0)+Vec(0.235*lift,0.26*lift,0.018)
        let stick = planted*actMatrix(tip)*Matrix.rotate(1.08-0.27*lift)*Matrix.move(0,-0.66,0)
        return Sample(show:self,time:t,fuse:actUnit(t/fuseDuration),opacity:alpha,
                      barrel:planted,incense:t < 0.29 ? stick : nil,incenseOpacity:actRamp(0.29,0.12,t))
    }

    private func light(_ sample: Sample) -> Light {
        let t = sample.time, d = t-fuseDuration
        var total: Float = 0, position = Vec.zero, color = Vec.zero
        func lamp(_ at: Vec, _ rgb: Vec, _ energy: Float) {
            position += at*energy
            color += rgb*energy
            total += energy
        }
        if let tip = sample.tip {
            lamp(tip,Vec(1,0.27,0.035),0.18*actPeak(t,-0.02,0.08,fuseDuration-0.02,fuseDuration+0.1))
        }
        // 两个地面短闪共用一个缓起缓灭的反光，空中余辉交叠，不跟随碎星闪烁。
        let mouth = ground+Vec(0,0.82*scale,0)
        lamp(mouth,Vec(1,0.34,0.07),0.82*actPeak(d,-0.055,0.065,0.265,0.66))
        for shell in shells {
            let age = t-shell.burst
            if t < shell.launch || age > 2 { continue }
            let u = actUnit((t-shell.launch)/(shell.burst-shell.launch-0.082))
            lamp(shell.path(mouth,u),Vec(1,0.43,0.09),0.24*actPeak(u,0,0.33,0.77,1))
            let glow = actPeak(age,-0.052,0.09,0.16,shell.willow ? 1.94 : 0.86)
            let tint = shell.color == Self.red ? Vec(1,0.245,0.085) : Vec(1,0.58,0.18)
            let at = shell.center+Vec(0,-0.28*max(0,age)*shell.radius,1.45)
            lamp(at,actMix(tint,Vec(1,0.72,0.37),actRamp(0.36,0,age)),glow*(shell.willow ? 1.77 : 1.35))
        }
        if total < 0.00001 { return Light(position:mouth,color:.zero,intensity:0) }
        return Light(position:position/total,color:color/total,intensity:min(1.8,total)*sample.opacity)
    }
}
