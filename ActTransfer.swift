// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import simd

struct ActTransfer {
    static let rack = [Vec(-1.016,1.12615,0.46),Vec(-0.632,1.14015,0.34),Vec(-0.100,1.12015,0.46),
                       Vec(0.284,1.13015,0.34),Vec(0.816,1.14315,0.46),Vec(1.159,1.12115,0.34)]
    static let showScale: Float = 1.30, rackScale: Float = 0.4953
    static let deck = Vec(0.257,0.438,0.239)
    static let travel: Float = 1.268
    static let home = Vec(0.284,1.627,0.205)
    static func show(_ slot: Int) -> Vec {
        let k = Float(slot)-2.5
        return Vec(k*2.12+0.25,4.16-k*k*0.018,0.9)
    }

    // 展开与归架共用轨迹。正在交接的一盘不延时，回到导轨上方等夹爪。
    static func flight(_ i: Int, _ k: Float, _ held: Bool = false, returning: Bool = false, depthStart: Float = 0.61) -> Matrix {
        let a = rack[i], b = show(i)
        let delay = returning ? Float(i+1)*0.026 : Float(i)*0.032
        let u = actUnit(k*1.16 - (held ? 0 : delay))
        let lift = a.y + actMix(held ? 0.42 : 0,1.38,actRamp(0,0.49,u))
        let f = actRamp(0.32,1,u), y = actMix(lift,b.y,f)+0.13*sin(f * .pi)
        let s = actMix(rackScale,showScale,actRamp(0.59,1,k))
        let z = actMix(-.pi/2,-(Float(i)-2.5)*0.012,actRamp(0.55,0.93,k))
        return Matrix.move(actMix(a.x,b.x,actRamp(0.44,0.92,k)),y,actMix(a.z,b.z,actRamp(depthStart,1,k))) * .rotate(z) * .scale(s,s,s)
    }

    let pinch: Vec, palmAngle: Float
    var slot = 0, initial: Matrix?
    var wrist = Vec.zero, palm = Quat(), width = rackScale
    var claw = home, grip: Float = 0, drawer: Float = 0, flap: Float = 0

    mutating func frame(_ t: Float, _ tape: Matrix?, _ body: Matrix) -> Matrix {
        let a = Self.rack[slot]
        let u = (t-0.62)*(1.99/1.8)
        func f(_ x: Float,_ y: Float) -> Float { actRamp(x,y,u) }
        flap = actPeak(t,0.13,0.29,2.42,2.54)
        drawer = actPeak(t,0.29,0.62,2.24,2.42)
        let catchUp = actRamp(0,0.58,t)
        let x = actMix(actMix(Self.home.x,a.x,catchUp),Self.deck.x,f(0.61,0.86))
        let z = actMix(Self.home.z,a.z,f(0,0.14)-f(1.02,1.21))
        let rise = actMix(0.42*catchUp,0.862,f(0.33,0.61))
        let drop = a.y+0.42515-Self.home.y
        let y = (drop*f(0.14,0.24)+rise+0.064*f(0.94,1.02))*(1-f(1.21,1.5))
        claw = Vec(actMix(x,Self.home.x,f(1.36,1.56)),Self.home.y+y,z)
        grip = f(0.24,0.33)-f(0.86,0.94)
        if t < 0.58 {
            // 接住悬停时的抬高、倾角和放大，收回途中逐渐归位。
            let rest = Self.flight(slot,1,true)
            if initial == nil { initial = tape.map { body.inverse * $0 * rest.inverse } ?? identity }
            let blend = actRamp(0.27,0,t)
            let offset = identity + (initial! - identity)*blend
            return body * offset * Self.flight(slot,1-t/0.58,true)
        }

        // 交接后，带壳和腕骨共用旋转中心。夹持点在磁带左端。
        let turn = actRamp(1.71,1.929,t), fall = actRamp(1.88,2.22,t)
        let rz = actMix(-0.86,0,turn)+0.107*sin(turn * .pi)
        let flat = actRamp(1.76,2.003,t)
        let rotation = Quat(angle: -Float.pi/2*flat,axis:Vec(1,0,0))*actRot(0,0,rz)
        width = actMix(0.64,1,turn)
        let wx = actMix(-0.727,-0.568,turn), wz = actMix(2.177,1.72,turn)+0.07*actArc(turn)
        // 转平时稍收腕，盘角从帽檐下掠过。
        let arc = actArc(turn)
        wrist = Vec(wx,actMix(1.626-0.09*arc,Self.deck.y,fall),wz)
        palm = rotation*actRot(.pi/2,0,-palmAngle)
        let hand = wrist + rotation.act(Vec(pinch.x+width*0.72,pinch.y+width*0.153+0.07*arc,pinch.z))
        // 先转正，再沿带壳的长边穿入指间。托盘左梁比带底高，落底前抽指。
        let k = actRamp(1.515,1.65,t)
        let side = 0.21*(1-actRamp(1.624,1.703,t))
        let size = actMix(Self.rackScale,width,k)
        let q = simd_slerp(actRot(0,0,-.pi/2),rotation,k)
        var pos = actMix(Vec(x,a.y+rise,a.z),hand+rotation.act(Vec(side,0,0)),k)
        wrist.x -= 0.178*actRamp(2.114,2.169,t)
        wrist.y += 0.111*actRamp(2.205,2.292,t)
        pos.z -= Self.travel*(1-drawer)
        return body * actMatrix(pos,q) * .scale(size,size,size)
    }
}
