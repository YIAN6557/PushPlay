// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import simd

// 先量弧长再取落脚点，弯道内外脚走的距离不同。
private struct ActPath {
    let knots: [Vec], lengths: [Float]
    init(_ points: [Vec]) {
        var table = [points[0]], sums: [Float] = [0]
        for i in 1..<points.count {
            let a = points[i-1], b = points[i]
            let prev = i > 1 ? points[i-2] : 2*a-b
            let next = i+1 < points.count ? points[i+1] : 2*b-a
            func tangent(_ u: Vec, _ v: Vec) -> Vec {
                let d = sqrt(simd_length(u)), e = sqrt(simd_length(v))
                return (u/d + v/e - (u+v)/(d+e))*sqrt(simd_distance(a,b))
            }
            let l = tangent(a-prev,b-a), r = tangent(b-a,next-b)
            for j in 1...32 {
                let t = Float(j)/32
                let p = actMix(a,b,t*t*(3-2*t)) + (l*(1-t)-r*t)*(t*(1-t))
                sums.append(sums.last! + simd_distance(table.last!,p))
                table.append(p)
            }
        }
        knots = table
        lengths = sums
    }
    func point(_ t: Float) -> Vec {
        let d = actUnit(t)*lengths.last!
        var lo = 0, hi = lengths.count-1
        while hi-lo > 1 {
            let mid = (lo+hi)/2
            if lengths[mid] > d { hi = mid } else { lo = mid }
        }
        return actMix(knots[lo],knots[hi],(d-lengths[lo])/(lengths[hi]-lengths[lo]))
    }
}

struct ActFoot {
    var sole: Vec
    var pitch: Float, yaw: Float
    // 鞋尖和鞋跟都以鞋底为轴滚动。
    func ankle(_ i: Int, _ profile: ActorProfile) -> Vec {
        let pivot = pitch > 0 ? -profile.heel[i] : profile.toe[i] + profile.toeRise*actRamp(0.07,0.245,-pitch)
        let dx = pivot*(1-cos(pitch))-profile.sole*sin(pitch)
        return sole + Vec(dx*cos(yaw),profile.sole*cos(pitch)-pivot*sin(pitch),dx*sin(yaw))
    }
}

struct ActStep {
    var at = Vec(ActRig.x,0,0)
    var angle: Float = 0, cartX: Float = 0, scale: Float = 1
    var step: Float = 0, move: Float = 0, start: Float = 0, stop: Float = 0, direction: Float = 1
    var feet = [ActFoot]()
    static let rest = ActWalk.travel(0,0,1,1).step(0)
}

struct ActWalk: Sendable {
    private let path: @Sendable (Float) -> ActStep
    private let count, first: Int
    private let stride: Float, quick: Bool, stepLength: Float?
    private let marks: [[(Vec,Float)]]
    private static let outer = ActPath([Vec(ActRig.x,0,0), Vec(-3.55,0,1.23),Vec(-3.2,0,2.24),Vec(-2.35,0,2.38),Vec(-1.41,0,2.14)])
    private static let front = ActPath([Vec(ActRig.x,0,0), Vec(-3.43,0,0.91),Vec(-2.95,0,1.74),Vec(-2.12,0,1.92),Vec(-1.414,0,1.83)])
    static let insert = ActWalk(7,false) { t in
        let a = 1.18*actPeak(t,0,0.19,0.26,0.63)-0.32*actRamp(0.74,1,t)
        return ActStep(at:front.point(t),angle:a)
    }
    static let board = ActWalk(7,false) { t in
        let a = 1.06*actPeak(t,0,0.264,0.294,0.646)+1.34*actRamp(0.65,1,t)
        return ActStep(at:outer.point(t),angle:a)
    }
    static let retreat = ActWalk(4,true,true) { k in
        let t = 1-k
        let a = 1.18*actPeak(t,0,0.23,0.26,0.63)-0.32*actRamp(0.74,1,t)
        return ActStep(at:front.point(t),angle:a)
    }
    static let down = ActWalk(4,false,true) { t in
        let a = 0.76*actRamp(0,0.32,t)+0.58*actRamp(0.53,1,t)
        return ActStep(at:outer.point(t),angle:a)
    }

    // 用步数控制节奏，长路改腾步。首尾各用 1.3 步匀加减速。
    private static func distance(_ step: Float, _ count: Int) -> Float {
        let n = Float(count), stride = n-1.3
        if step < 1.3 { return step*step/(2.6*stride) }
        if step > stride { return 1-(n-step)*(n-step)/(2.6*stride) }
        return (step-0.65)/stride
    }

    static func travel(_ x0: Float, _ x1: Float, _ s0: Float, _ s1: Float, _ seconds: Float = 1) -> ActWalk {
        let logRatio = log(s1/s0), ds = s1-s0
        let d = (x1-x0+ActRig.x*ds)*(abs(ds)>0.00001 ? logRatio/ds : 1/s0)
        // 保留前后脚顺序，最多每秒 5.4 步。
        let pairs = min((abs(d)/1.26+0.15).rounded(),floor((5.4*seconds-1)/2))
        let count = max(3,1+2*Int(pairs)), length = abs(d)/(Float(count)-1.3)
        return ActWalk(count,d < 0,length > 0.74,length) { t in
            let scale = t == 1 ? s1 : s0*exp(logRatio*t)
            let k = abs(ds)>0.00001 ? (scale-s0)/ds : t
            let x = t == 1 ? x1 : actMix(x0,x1,k)
            return ActStep(at:Vec(x+ActRig.x*scale,0,0),cartX:x,scale:scale)
        }
    }

    // 地面上从一点到另一点。先转向去路，到站前转到要用的朝向；退步时一路匀转。
    static func dash(_ a: Vec, _ b: Vec, _ from: Float, _ to: Float, seconds: Float, facing: Bool = true) -> ActWalk {
        let d = simd_distance(a,b)
        let way = atan2(b.z-a.z,b.x-a.x)
        let heading = way+2 * .pi*((from-way)/(2 * .pi)).rounded()
        let pairs = min((d/1.26+0.15).rounded(),floor((5.4*seconds-1)/2))
        let count = max(3,1+2*Int(pairs)), length = d/(Float(count)-1.3)
        // 路长时到跟前才转身，尾巴不会扫过半辆车。
        let late = max(0.58,1-1.1/max(d,0.01))
        return ActWalk(count,false,length > 0.74,length) { t in
            let turn = facing ? actMix(actMix(from,heading,actRamp(0,0.42,t)),to,actRamp(late,1,t)) : actMix(from,to,actRamp(0,1,t))
            return ActStep(at:actMix(a,b,t),angle:turn)
        }
    }

    private init(_ n: Int, _ reverse: Bool, _ quick: Bool = false, _ stepLength: Float? = nil, _ f: @escaping @Sendable (Float) -> ActStep) {
        count = n
        self.quick = quick
        self.stepLength = stepLength
        first = reverse ? 1 : 0
        let steps = Float(n)-1.3
        stride = steps
        path = f
        marks = [Float(1),-1].map { side in
            (0...n+1).map { j in
                let run = stepLength == nil ? Float(j)/Float(n) : Self.distance(Float(min(j,n)),n)
                let t = quick ? min(1,run) : actUnit((Float(j)-1.15)/steps), p = f(t)
                let x: Float = t == 0 || t == 1 ? -0.155*side : 0
                let offset = Quat(angle:-p.angle,axis:actUp).act(Vec(x,0,0.195*side))
                return (p.at+offset*p.scale,p.angle)
            }
        }
    }

    // 急退时腾步，缩短单脚着地时间，换脚前后经过同一收脚姿势。
    private func bound(_ t: Float, _ at: ActStep) -> ActStep {
        var p = at
        let n = Float(count), u = n*t
        p.step = u+Float(first)
        p.direction = first == 0 ? 1 : -1
        p.move = actPeak(u,0,0.87,n-0.87,n)
        p.start = actPeak(u,0,0.29,0.29,1.22)
        p.stop = actPeak(u,n-1.42,n-0.49,n-0.49,n)
        for i in 0...1 {
            let s: Float = i == 0 ? 1 : -1, off = i ^ first
            let middle = 2*Int(((u-Float(off))/2).rounded())+off
            let j = u < 0.5 ? 0 : (u > n-0.5 ? count : middle)
            let half = off == 1 && u < 1 || off != count%2 && u > n-1
            let a = marks[i][j], v = (u-Float(j))*(half ? 2 : 1)
            var sole = Quat(angle:p.angle,axis:actUp).act((a.0-p.at)/p.scale)
            if let stepLength {
                // 只在离地后收腿。路程越长，支撑期越短，落脚点仍锁在地面。
                let edge = j == 0 || j == count
                let reach = actMix(0.275,0.125,actRamp(1.4,4.5,stepLength))
                let dx = sole.x + (edge ? 0.155*s : 0)
                let d = max(abs(v)/(edge ? 0.7 : 0.45),abs(dx)/reach)
                let rise = actRamp(0.2,0.8,d), tuck = actRamp(0.34,1,d)
                let lift = actRamp(0.08,0.91,abs(v))
                let stretch = actMix(reach,0.36,actRamp(0.04,0.37,abs(v)))
                let toe = edge ? -0.155*s : (v < 0 ? stretch : -stretch)*p.direction
                sole.x = actMix(sole.x,toe*(1-actRamp(0.37,1,abs(v))),tuck)
                sole.y = rise*(0.03+(0.125+0.012*s)*lift)
                sole.z = actMix(sole.z,s*0.235,tuck)
                let pitch = rise*(-0.16*lift-0.075*sin(.pi*v)*p.direction)
                p.feet.append(ActFoot(sole:sole,pitch:pitch,yaw:0.06*s))
                continue
            }
            let r = actRamp(0.09,0.95,abs(v)), tuck = actRamp(0.12,0.55,abs(v))
            sole.x = actMix(sole.x,-0.17*p.direction*(v < 0 ? -1 : 1),tuck)*(1-r)
            sole.y = r*(0.132+0.012*s)
            sole.z = actMix(sole.z,s*0.24,tuck)
            let pitch = -0.16*r-0.048*sin(.pi*v)*p.direction*p.move
            p.feet.append(ActFoot(sole:sole,pitch:pitch,yaw:(a.1-p.angle)*(1-tuck)+0.06*s))
        }
        return p
    }

    func step(_ t: Float) -> ActStep {
        let n = Float(count)
        var p = path(stepLength == nil ? t : Self.distance(n*t,count))
        if quick { return bound(t,p) }
        let u = t*stride+0.65
        let phase = stepLength != nil ? n*t : u < 1 ? t*stride/0.35 : (u > n-1 ? n-(1-t)*stride/0.35 : u)
        p.step = phase+Float(first)
        p.direction = first == 1 ? -1 : 1
        p.move = actPeak(phase,0,0.96,n-0.96,n)
        p.start = actPeak(phase,0,0.24,0.24,1)
        p.stop = actPeak(phase,n-1.15,n-0.46,n-0.46,n)
        for i in 0...1 {
            let s: Float = i == 0 ? 1 : -1
            let off = i ^ first, j = 2*Int(floor((phase-Float(off))/2))+off
            let f = phase-Float(j), k = actRamp(j == 0 ? 0.14 : 0.06,0.94,f)
            let a = marks[i][max(0,j)], b = marks[i][min(count+1,j+2)]
            let pos = (actMix(a.0,b.0,k)-p.at)/p.scale
            var sole = Quat(angle:p.angle,axis:actUp).act(pos)
            let lift = sin(k*Float.pi)
            sole.y = (0.155+0.012*s)*lift
            sole.z += s*0.023*lift
            let yaw = actMix(a.1,b.1,k)-p.angle+s*0.06
            let toe = f < 1 ? actRamp(0.55,0.17,f) : actRamp(1.74,2,f)
            let heel = actPeak(f,0.48,0.84,1.01,1.27)
            let pitch = p.direction*(0.175*heel-0.232*toe)*p.move
            p.feet.append(ActFoot(sole:sole,pitch:pitch,yaw:yaw))
        }
        return p
    }
}
