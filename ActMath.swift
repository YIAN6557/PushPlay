// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import simd

typealias Quat = simd_quatf
let actUp = Vec(0,1,0)
@inline(never) func actRot(_ x: Float,_ y: Float, _ z: Float) -> Quat {
    Quat(angle:y,axis:actUp) * Quat(angle:x,axis:Vec(1,0,0)) * Quat(angle:z,axis:Vec(0,0,1))
}

func actMatrix(_ p: Vec, _ q: Quat = Quat(ix:0,iy:0,iz:0,r:1)) -> Matrix {
    var m = Matrix(q)
    m.columns.3 = Four(p,1)
    return m
}

func actPoint(_ m: Matrix, _ p: Vec = .zero) -> Vec {
    let v = m * Four(p,1)
    return Vec(v.x,v.y,v.z)
}

func actUnit(_ x: Float) -> Float { min(1,max(0,x)) }
func actMix(_ a: Float, _ b: Float, _ k: Float) -> Float { a + (b-a)*k }
func actMix(_ a: Vec, _ b: Vec, _ k: Float) -> Vec { a + (b-a)*k }

func actRamp(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = actUnit((x-a)/(b-a))
    return t*t*(3-2*t)
}

@inline(never) func actPeak(_ t: Float, _ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Float {
    actRamp(a,b,t)*actRamp(d,c,t)
}

func actRoll(_ x: Float) -> Float {
    let t = actUnit(x)
    if t < 0.12 { return t*t/0.1968 }
    return t < 0.76 ? (t-0.06)/0.82 : 1-(1-t)*(1-t)/0.3936
}

func actArc(_ x: Float) -> Float { 4*x*(1-x) }

// 各动作独立取随机数。
struct ActRandom {
    var seed: UInt64
    mutating func unit() -> Float {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Float(seed >> 40) / 16777216
    }
}

struct ActSpring {
    private var value: Float = 0, speed: Float = 0
    mutating func follow(_ target: Float, _ dt: Float, _ rate: Float, _ drag: Float) -> Float {
        let steps = max(1,Int(ceil(dt*120)))
        let h = dt/Float(steps)
        for _ in 0..<steps {
            speed += ((target-value)*rate-speed*drag)*rate*h
            value += speed*h
        }
        return value
    }
}

// 同骨架共用的路线、动作时刻与左右后缀。
enum ActRig {
    static let x: Float = -3.36, land: Float = 1.82
    static let sides = ["L","R"]
}

// 清单按值传入。角色沿用骨名、表情通道和材质语义，尺寸以车体单位计。
struct ActorProfile: Sendable {
    static let raccoon = ActorProfile()
    var root = "raccoon", model = "raccoon", coat = "raccoon_coat", extra = "extra"
    var grain = "paw", paw = "paw", eyelids = "eyelids", cornea = "cornea"
    var leftPaw = "paw_L", mirrored = "paw_R", wristNode = "wrist_", cookie = "cookie"
    var eyeNode = "eye_", lidNode = "eyelids_", corneaNode = "cornea_"
    var trunkShadow = Four(2.54,2.05,0.24,-0.31)

    // 站姿、肩髋、眼窝和鞋底。
    var bone: Float = 0.42, pelvis: Float = 0.933, hipRadius: Float = 0.17
    var shoulder = Vec(0,0.65,0.36), neck: Float = 0.768, chin: Float = 0.207
    var socket = Vec(0.528,0.403,0.258), cheek = Vec(0.5,0.39,0)
    var sightHeight = SIMD2<Float>(2.13,3.62)
    var toe = SIMD2<Float>(0.31,0.383), heel = SIMD2<Float>(0.204,0.115)
    var sole: Float = 0.13, toeRise: Float = 0.061

    // 衣物和配件的局部挂点。左右和尾节顺序同骨架。
    var hem = Four(0.019,0.232,-0.172,0.197), waist = Four(0.034,0.397,-0.144,0.455)
    var cuff = Vec(0.006,-0.27,0)
    var ears = [Vec(-0.056,0.757,0.591),Vec(-0.056,0.721,-0.591)]
    var cords = [Vec(0.405,0.624,0.043),Vec(0.402,0.628,-0.094)]
    var tail = [Vec(-0.32,-0.05,0),Vec(-0.221259993385,-0.311980005866,0.0626899986179),Vec(-0.196979996306,-0.219309996278,0.232280005352),
                Vec(-0.241960002691,0.108850004652,0.168689990859),Vec(-0.0958300016704,0.272099994356,0.0500099997211)]
    var bag = Vec(0.451,0.286,-0.247)

    // 手、座垫与道具的接触点。
    var handle = Vec(-2.62,1.42,0.284), seat = Vec(0.18,2.34,0.39)
    var palmAngle: Float = 0.29, palmScale: Float = 0.001
    var palmBase = Vec(-0.099,0.031,0), sleeveEnd = Vec(0,-0.258,0)
    var pinch = Vec(0.105,0.06,0), button = Vec(-1.0698,0.444,1.0267)
    var brace = Vec(-0.44,2.141,0.31), pad = Vec(-0.14,0.059,0.59)
    var lap = Vec(0.389,0.376,0.064), rear = Vec(-0.185,-0.1725,0.667)
    var scratch = Vec(0.259,0.306,0.583), yawn = Vec(0.577,0.11,0.091)
    var curl = [Vec(0.429,0.428,-0.477),Vec(0.361,0.454,-0.86)]
    var brim = Vec(0.1722,0.2688,1.0123), earphone = Vec(0.076,0.206,-0.923)
    var treat = Vec(0.1677,0.0501,0.06), pocket = Vec(0.61,0.507,-0.234), mouth = Vec(0.833,0.019,-0.031)
}
