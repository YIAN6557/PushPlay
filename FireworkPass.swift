// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Metal
import simd

// 一个实例是一段带亮芯的轨迹，或一小片纸。只写当前帧在用的部分。
private struct Spark {
    let start, end, tint, style: Four
}

final class FireworkPass {
    let states: [MTLRenderPipelineState]
    private let props: FireworkProps, pipeline: MTLRenderPipelineState
    private let ring: [MTLBuffer]
    private static let capacity = 4096
    private var count = 0, bounds = Four.zero
    private(set) var light: Firework.Light?

    // 切换新春版后和下车动作并行准备。中途取消不把结果交给渲染器。
    static func prepare(_ device: MTLDevice, _ directory: URL) async throws -> FireworkPass {
        try Task.checkCancellation()
        let pass = try autoreleasepool { try FireworkPass(device,directory) }
        try Task.checkCancellation()
        return pass
    }

    init(_ device: MTLDevice, _ directory: URL) throws {
        let library = try Program.library(directory,device,fireworks:true)
        states = try Program.pipelines(device,library)
        props = try FireworkProps(device,library)
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name:"sparkVertex")
        d.fragmentFunction = library.makeFunction(name:"sparkSurface")
        d.depthAttachmentPixelFormat = .depth32Float
        d.rasterSampleCount = 4
        let a = d.colorAttachments[0]!
        a.pixelFormat = .bgra8Unorm
        a.isBlendingEnabled = true
        a.sourceRGBBlendFactor = .one
        a.sourceAlphaBlendFactor = .one
        a.destinationRGBBlendFactor = .oneMinusSourceAlpha
        a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline = try device.makeRenderPipelineState(descriptor:d)
        ring = try (0..<3).map { _ in
            guard let b = device.makeBuffer(length:Self.capacity*MemoryLayout<Spark>.stride,options:.storageModeShared)
            else { throw Failure("烟花轨迹缓冲区分配失败") }
            return b
        }
    }

    func update(_ sample: Firework.Sample, _ view: View, _ slot: Int) throws {
        light = sample.light
        let show = sample.show, p = view.project(Four(show.ground,1)), unit = view.camera.w
        let left = p.x-(show.side > 0 ? show.margin : show.width-show.margin)*unit
        bounds = Four(left,p.y-show.height*unit,left+show.width*unit,p.y)
        let painter = Sparks(sample,ring[slot])
        painter.run()
        count = painter.count
        if count > Self.capacity { throw Failure("烟花轨迹过多") }
    }

    #if FIREWORK_CHECK
    func snapshot(_ slot: Int) -> Data {
        Data(bytes:ring[slot].contents(),count:count*MemoryLayout<Spark>.stride)
    }
    #endif

    func drawProps(_ e: MTLRenderCommandEncoder, _ s: Firework.Sample) {
        props.draw(e,barrel:s.barrel,incense:s.incense,fuse:s.fuse,opacity:s.opacity,incenseOpacity:s.incenseOpacity)
    }

    func draw(_ e: MTLRenderCommandEncoder, _ slot: Int) {
        guard count > 0 else { return }
        e.setCullMode(.none)
        e.setRenderPipelineState(pipeline)
        e.setVertexBuffer(ring[slot],offset:0,index:0)
        e.setFragmentBytes(&bounds,length:MemoryLayout<Four>.stride,index:0)
        e.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4,instanceCount:count)
    }
}

private let tau = Float.pi*2
private let amber = Firework.gold, scarlet = Firework.red, hot = Firework.white

private final class Sparks {
    let frame: Firework.Sample, show: Firework
    let buffer: UnsafeMutableBufferPointer<Spark>
    var count = 0
    let origin: Vec, k: Float

    init(_ frame: Firework.Sample, _ storage: MTLBuffer) {
        self.frame = frame
        show = frame.show
        buffer = UnsafeMutableBufferPointer(start:storage.contents().assumingMemoryBound(to:Spark.self),
                                           count:storage.length/MemoryLayout<Spark>.stride)
        k = show.scale
        origin = show.ground+Vec(0,0.82*show.scale,0)
    }

    enum Shape: Int { case streak, light, mist, paper, shadow, star, ribbon }
    func mark(_ shape: Shape, _ a: Vec, _ b: Vec, _ radius: Float, _ color: Vec, _ opacity: Float,
              taper: Float = 1, heat: Float = 0, angle: Float = 0) {
        guard opacity > 0.003, radius > 0 else { return }
        if count < buffer.count {
            buffer[count] = Spark(start:Four(a,radius),end:Four(b,Float(shape.rawValue)),
                                  tint:Four(color,actUnit(opacity)*frame.opacity),style:Four(taper,heat,angle,0))
        }
        count += 1
    }

    func glow(_ p: Vec, _ size: Float, _ color: Vec, _ strength: Float, star: Bool = false) {
        mark(star ? .star : .light,p,p,size,color,strength)
    }

    func run() {
        let t = frame.time, d = t-show.fuseDuration
        if let barrel = frame.barrel {
            let foot = actPoint(barrel,.zero)
            let contact = actRamp(0.18,0,abs(foot.y-show.ground.y))
            mark(.shadow,foot,foot,0.46*k,Vec(0.17,0.046,0.012),0.35*contact)
        }
        if let stick = frame.incense {
            let tip = actPoint(stick,Vec(0,0.66,0))
            glow(tip,0.105*k,scarlet,0.72*frame.incenseOpacity)
            smoke(tip,t,0.56,frame.incenseOpacity,thin:true)
        }
        if t >= 0, d < 0.38, let barrel = frame.barrel, let tip = frame.tip {
            let strength = actRamp(0.17,0,d)
            smoke(tip,t,0.38,actRamp(0.38,0,d))
            glow(tip,0.29*k,Vec(1,0.37,0.03),0.76*strength,star:true)
            // 每粒按出生时的引线位置发射，火星离开后不随线头后退。
            var rng = ActRandom(seed:show.seed)
            for i in 0..<22 {
                let life = 0.095+0.114*rng.unit(), angle = tau*rng.unit()
                let speed = (1.1+1.37*rng.unit())*k, width = (0.009+0.009*rng.unit())*k
                let age = (t+Float(i)*0.031).truncatingRemainder(dividingBy:life)
                if age > t || age < d { continue }
                let start = actPoint(barrel,FireworkProps.tip((t-age)/show.fuseDuration))
                let v = Vec(sin(angle),cos(angle)+0.35,0)*speed
                let end = start+v*age-Vec(0,age*age*6*k,0)
                mark(.streak,end-v*min(age,0.033),end,width,amber,actRamp(life,life*0.4,age),taper:0.16,heat:1)
            }
        }
        if d < 0 { return }
        if d < 1.52 { crack(d,0) }
        let second = t-show.pops.1
        if second >= 0 && second < 1.52 { crack(second,1) }
        for shell in show.shells where t >= shell.launch && t < shell.burst+2.04 {
            if t < shell.burst+0.29 { rocket(shell,t-shell.launch) }
            if t >= shell.burst { bloom(shell,t-shell.burst) }
        }
    }

    // 香烟为连续细丝，药烟稍粗，风向随高度缓慢变化。
    func smoke(_ tip: Vec, _ t: Float, _ height: Float, _ strength: Float, thin: Bool = false) {
        var last = tip
        for i in 1...32 {
            let u = Float(i)/32, phase = 7*u-4*t
            let dx = u*(0.095+0.074*sin(phase)+0.048*sin(phase*1.87))
            let p = tip+Vec(dx,height*u,0)*k
            let width = (thin ? 0.012 : 0.03)+u*(thin ? 0.024 : 0.081)
            mark(.mist,last,p,width*k,Vec(0.83,0.76,0.68),strength*(1-u)*0.20)
            last = p
        }
    }

    func crack(_ age: Float, _ index: Int) {
        var rng = ActRandom(seed:show.seed &+ UInt64(index)*995)
        let flash = actRamp(0.162,0.028,age)
        glow(origin,1.16*k,Vec(1,0.34,0.07),flash,star:true)
        for j in 0..<8 {
            let a = Float(j)*2.4, dx = cos(a)*0.51+0.24
            let p = origin+Vec(dx,0.64+0.32*sin(a),0)*age*k
            mark(.mist,p,p,k*(0.125+age*0.49),Vec(0.96,0.73,0.55),0.155*actRamp(0.75,0,age))
        }
        for i in 0..<42 {
            let a = (rng.unit()-0.5)*3.55, speed = 1.39+3.34*rng.unit()
            let v = Vec(sin(a)*show.side*(sin(a) < 0 ? 0.68 : 1),cos(a),0)*speed*k
            let life = 0.108+rng.unit()*0.18
            let p = origin+v*age-Vec(0,4*age*age*k,0)
            mark(.streak,p-v*min(0.066,age),p,0.024*k,i%3 == 0 ? scarlet : amber,actRamp(life,life*0.52,age),
                 taper:0.12,heat:1)
        }
        for i in 0..<24 {
            let dx = (rng.unit()-0.43)*2.8, dy = 1.95+3.76*rng.unit(), z = rng.unit()-0.55
            let size = 0.032+0.036*rng.unit(), phase = tau*rng.unit()
            let angle = phase+age*(7+rng.unit()*11)
            let y = max(-0.795,(dy+1.34)*(1-exp(-3.3*age))/3.3-age*2.23)
            let x = (dx*(1-exp(-2.3*age))/2.3+0.11*age*sin(angle))*show.side
            let p = origin+Vec(x,y,z*age)*k
            let bend = 0.26+0.46*abs(cos(phase+angle*0.59))
            mark(.paper,p,p,size*k,i%6 == 0 ? amber : Vec(0.94,0.032,0.012),actRamp(1.44,0.76,age),
                 taper:bend,heat:0.5+0.5*sin(angle),angle:angle)
        }
    }

    func rocket(_ shell: Firework.Shell, _ age: Float) {
        let flight = shell.burst-shell.launch-0.082
        let u = actUnit(age/flight)
        let head = shell.path(origin,u)
        let out = actRamp(flight+0.095,flight,age)
        glow(origin,0.49*k,amber,actRamp(0.19,0,age),star:true)
        glow(head,0.39*k,amber,0.94*out,star:true)
        var rng = ActRandom(seed:shell.seed)
        var last = head
        for i in 1...18 {
            let f = Float(i)/18, dt = f*0.229
            let p = shell.path(origin,actUnit((age-dt)/flight))
            if age-dt < flight {
                mark(.ribbon,p,last,k*(0.037-0.028*f),Vec(1,0.45,0.034),(1-f*f)*actRamp(flight+0.1,flight,age-dt),
                     heat:1-f)
            }
            if age <= dt { break }
            last = p
        }
        // 在固定时刻脱落。年龄只决定运动，不重新抽取方向。
        for i in 0..<min(180,Int(age*180)+1) {
            let life = 0.19+0.24*rng.unit(), side = rng.unit()-0.5
            let dt = age-Float(i)/180
            if dt > min(age,life) || age-dt > flight { continue }
            let p = shell.path(origin,(age-dt)/flight)
            let drift = Vec(side*1.20,-2.17*dt,0)*dt*k
            let spark = p+drift
            mark(.streak,spark,spark+Vec(-side*0.04,0.027,0)*k,0.014*k,amber,actRamp(life,0.071,dt),taper:0.35,heat:0.56)
        }
    }

    // 最后一响抛出少量红纸和金箔，翻过来时反光，落到车后。
    func confetti(_ shell: Firework.Shell, _ age: Float) {
        var rng = ActRandom(seed:shell.seed &+ 181)
        for i in 0..<28 {
            let dx = (rng.unit()-0.5)*2.6, phase = rng.unit()*tau
            let size = 0.038+0.026*rng.unit(), rate = 5.6+4.2*rng.unit()
            let t = age-0.22-rng.unit()*0.39
            let life = 1.10+rng.unit()*0.44
            if t <= 0 || t >= life { continue }
            let u = t/life
            let x = dx*(1-exp(-2.8*t))+0.082*sin(phase+t*5)
            let y = 0.23*sin(phase)*(1-exp(-5*t))-1.72*u*u
            let at = shell.center+Vec(x,y,0)*shell.radius-Vec(0,0,1.56)
            let angle = phase+rate*t
            let alpha = actPeak(u,0,0.22,0.68,1)
            mark(.paper,at,at,size*k,i%4 == 0 ? Vec(0.93,0.052,0.026) : amber,alpha,
                 taper:0.34+0.42*abs(sin(angle)),heat:0.56+0.44*sin(angle),angle:angle)
        }
    }

    func bloom(_ shell: Firework.Shell, _ age: Float) {
        let willow = shell.willow, radius = shell.radius
        let span: Float = willow ? 2.01 : 1.34
        if age > span { return }
        if willow { confetti(shell,age) }
        let p = shell.center
        let flash = actRamp(0.33,0.031,age)
        glow(p,radius*1.08,shell.color,0.57*actRamp(0.79,0,age))
        glow(p,radius*0.58,amber,flash,star:true)
        let rays = willow ? 116 : 86
        var rng = ActRandom(seed:shell.seed)
        let spin = tau*rng.unit()
        for i in 0..<rays {
            // 三层不同初速。内蕊迟半拍绽放，外冠受风偏斜。
            let fraction = Float(i)/Float(rays)
            let a = spin+Float(i)*2.3999632+(rng.unit()-0.5)*0.104
            let inner = fraction >= 0.66
            let ring: Float = !inner ? 1 : fraction < 0.84 ? 0.58 : 0.29
            let speed = ring*(0.73+0.29*rng.unit())
            let life = span*(0.61+0.39*rng.unit())*(inner ? 0.79 : 1)
            let drift = rng.unit()-0.5, phase = tau*rng.unit()
            let delay = 0.063*rng.unit()+(inner ? (willow ? 0.225 : 0.112) : 0)
            let blink = rng.unit()
            let thickness = (willow ? 0.0068+0.006*rng.unit() : 0.0107+0.009*rng.unit())*radius
            let t = age-delay
            if t <= 0 || t >= life { continue }
            let u = t/life
            let dir = Vec(cos(a),sin(a),0)*speed
            let gravity: Float = willow ? 0.334 : 0.339
            let drag: Float = willow ? 2.51 : 3.63
            func point(_ b: Float) -> Vec {
                let dist = 1-exp(-drag*b)
                let wind = drift*0.097*b*b+0.011*b*sin(phase+9*b)
                let curl = (drift*0.32+0.021)*b*dist
                let radial = dir*dist+Vec(-dir.y,dir.x,0)*curl
                return p+(radial+Vec(wind,-gravity*b*b,0))*radius
            }
            var tint = inner ? (shell.color == scarlet ? amber : scarlet) : shell.color
            if willow { tint = inner ? Vec(1,0.79,0.27) : amber }
            else if i%19 == 2 { tint = Firework.jade }
            else if i%9 == 0 { tint = hot }
            let ember = Vec(1,0.13,0.018)
            let start = actMix(hot,amber,actRamp(0,0.14,t))
            let burning = actMix(start,tint,actRamp(0.064,0.226,t))
            let color = actMix(burning,ember,actRamp(0.56,1,u))
            let heat = actRamp(0.92,0.22,u)
            let flicker = blink < 0.38 ? 1-0.64*actRamp(0.25,0.62,u)*pow(sin(t*14+phase),4) : 1
            let fade = actRamp(1,0.64,u)*flicker
            let length: Float = willow ? 0.68 : 0.336
            let tail = min(t,length*(0.64+0.59*blink))
            let n = willow ? 12 : 6
            var head = point(t)
            let glint = 0.6+0.4*cos(phase+17*t)
            glow(head,thickness*(5+glint*2),tint,(0.38+glint*0.36)*fade)
            let tangent = head-point(max(0,t-0.028))
            mark(.streak,head-tangent*0.72,head,thickness*1.07,color,fade,taper:0.38,heat:heat)
            for j in 1...n {
                let q = Float(j)/Float(n), b = t-tail*q
                let foot = point(b)
                let alpha = fade*(1.15-q*0.96)*actRamp(-0.036,0.052,b)
                let glow = actMix(color,Vec(1,0.33,0.038),q*(willow ? 0.61 : 0.25))
                let size = thickness*(1.0-0.49*q)
                mark(.ribbon,foot,head,size,glow,alpha,taper:0.93,heat:heat*(1-q*0.86))
                head = foot
            }
            // 主枝上剥落的细小火屑，缓缓落在尾焰两侧。
            let grains = willow ? 11 : 5
            for j in 0..<grains {
                let v = (Float(j)+0.5+0.45*sin(phase+Float(j)*2.041))/Float(grains)
                let b = v*life, dt = t-b
                if dt <= 0 || dt > 0.64 { continue }
                let shift = Vec(0.23*sin(phase+117*v),-0.49*dt,0)*dt*radius
                let dust = point(b)+shift
                let alpha = fade*actPeak(dt,0,0.05,0.12,0.64)*(0.57+0.37*cos(phase+v*32+t*22))
                mark(.streak,dust,dust+Vec(0,0.008*radius,0),thickness*0.46,amber,alpha,heat:0.72)
            }
        }
    }
}
