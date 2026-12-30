// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Metal
import CoreGraphics
import CoreText
import simd

// 与 Geometry.metal 的 Vertex 一一对应。颜色的第四项是灯纸透光率或纸屑透明度。
private struct FestVertex {
    var x, y, z: Float
    var nx, ny, nz: Int16
    var nw: Int16 = 0, tx: UInt32 = 0, ty: UInt32 = 0
    var u, v: Float
    var r, g, b, a: Float16
    var joints: UInt32 = 0, weights: UInt32 = 0, metal: UInt32, morph: UInt32 = 0

    init(_ p: Vec, _ n: Vec, _ color: Four, _ leaf: Float, _ s: Float = -1, _ t: Float = 0) {
        x = p.x; y = p.y; z = p.z
        nx = Int16(n.x*32767); ny = Int16(n.y*32767); nz = Int16(n.z*32767)
        u = s; v = t
        r = Float16(color.x); g = Float16(color.y); b = Float16(color.z); a = Float16(color.w)
        metal = UInt32((leaf*255).rounded())
    }
}

private let red = 0xdf1517, wine = 0x780811, gold = 0xfbb547, light = 0xffdc81
private let brass = 0xb66924, ink = 0x342024, jade = 0x087368
private let tau = 2*Float.pi, up = Vec(0,1,0), forward = Vec(0,0,1)
private let back = Vec(-1.991,2.94,0), front = Vec(2.862,2.94,-0.12)
private let fu = Vec(2.217,2.94,-0.12), wick = Vec(-1.737,1.917,0.758)
private let gap: Float = 0.087, limit = 208

private func linearTint(_ hex: Int) -> Four {
    func linear(_ shift: Int) -> Float {
        let c = Float((hex >> shift) & 255)/255
        return c <= 0.04045 ? c/12.92 : pow((c+0.055)/1.055,2.4)
    }
    return Four(linear(16),linear(8),linear(0),0)
}

// 同轴的零件焊成一件。球珠、金环、丝线和灯纸共享一套网格索引。
private final class Trim {
    var vertices = [FestVertex](), indices = [UInt16]()
    func grid(_ columns: Int, _ rows: Int, _ tint: Int, tube: Bool = false, poles: Bool = false,
              _ sample: (Int,Int) -> (Vec,Vec)) {
        let start = vertices.count, color = linearTint(tint)
        let metal: Float = tint == ink ? 0.56 : tint == gold || tint == light || tint == brass ? 0.78 : 0.09
        for j in 0...rows {
            for i in 0...columns {
                let (p,n) = sample(i,j)
                vertices.append(FestVertex(p,n,color,metal))
                if i < columns && j < rows {
                    let a = UInt16(start+j*(columns+1)+i), b = a+UInt16(columns+1)
                    if tube { indices += [a,b,b+1,a,b+1,a+1] }
                    else {
                        if !poles || j > 0 { indices += [a,a+1,b] }
                        if !poles || j+1 < rows { indices += [b+1,b,a+1] }
                    }
                }
            }
        }
    }
    func ring(_ y: Float, _ r: Float, _ h: Float, _ tint: Int, _ top: Float? = nil,
              _ n: Int = 16, x: Float = 0, z: Float = 0, angle: Float = 0) {
        let upper = top ?? r, c = Vec(x,y,z), q = simd_quatf(angle:angle,axis:forward)
        let axis = q.act(up), slope = (r-upper)/h
        let rim = (0...n).map { i -> Vec in
            let a = tau*Float(i)/Float(n)
            return q.act(Vec(sin(a),0,cos(a)))
        }
        grid(n,1,tint) { i,j in
            let center = c+axis*(j == 0 ? -h/2 : h/2)
            return (center+rim[i]*(j == 0 ? r : upper),normalize(rim[i]+axis*slope))
        }
        for s: Float in [-1,1] {
            let a = UInt16(vertices.count), center = c+axis*(s*h/2), color = vertices[Int(a)-1]
            vertices.append(color)
            for i in 0...n {
                let b = a+1+UInt16(i)
                vertices.append(color)
                let p = center+rim[i]*(s < 0 ? r : upper)
                vertices[Int(b)].x = p.x; vertices[Int(b)].y = p.y; vertices[Int(b)].z = p.z
                if i < n { indices += s > 0 ? [a,b,b+1] : [a,b+1,b] }
            }
            vertices[Int(a)].x = center.x; vertices[Int(a)].y = center.y; vertices[Int(a)].z = center.z
            let normal = s*axis*32767
            for i in Int(a)..<vertices.count {
                vertices[i].nx = Int16(normal.x); vertices[i].ny = Int16(normal.y); vertices[i].nz = Int16(normal.z)
            }
        }
    }
    func bead(_ center: Vec, _ r: Float, _ tint: Int) {
        grid(12,8,tint,poles:true) { i,j in
            let a = tau*Float(i)/12, b = .pi*Float(j)/8
            let n = Vec(-cos(a)*sin(b),-cos(b),sin(a)*sin(b))
            return (center+n*r,n)
        }
    }
    // 向心 Catmull-Rom。按弧长放置六边形截面，沿弯折处逐段转动法线。
    func cord(_ points: [Vec], _ radius: Float, _ tint: Int, _ steps: Int) {
        let last = points.count-1
        func point(_ t: Float) -> Vec {
            if last == 1 { return points[0]+(points[1]-points[0])*t }
            let s = t*Float(last), i = min(last-1,Int(s)), u = s-Float(i)
            let b = points[i], c = points[i+1]
            let a = i == 0 ? b+b-c : points[i-1], d = i == last-1 ? c+c-b : points[i+2]
            let f = sqrt(distance(a,b)), g = sqrt(distance(b,c)), h = sqrt(distance(c,d))
            let m = ((b-a)/f-(c-a)/(f+g)+(c-b)/g)*g
            let n = ((c-b)/g-(d-b)/(g+h)+(d-c)/h)*g
            return b+(c-b)*(u*u*(3-2*u))+m*(u*(1-u)*(1-u))-n*(u*u*(1-u))
        }
        var arc: [Float] = [0], prev = points[0]
        let samples = last == 1 ? 1 : 200
        for i in 1...samples {
            let p = point(Float(i)/Float(samples))
            arc.append(arc.last!+distance(p,prev)); prev = p
        }
        var ix = 1, tangent = Vec.zero, normal = Vec.zero, binormal = Vec.zero, p = Vec.zero
        grid(6,steps,tint,tube:true) { i,j in
            if i == 0 {
                let d = arc.last!*Float(j)/Float(steps)
                while ix < samples && arc[ix] < d { ix += 1 }
                let t = (Float(ix-1)+(d-arc[ix-1])/(arc[ix]-arc[ix-1]))/Float(samples)
                p = point(t)
                let axis = normalize(point(min(1,t+0.0001))-point(max(0,t-0.0001)))
                if j == 0 {
                    let v = abs(axis.x) < abs(axis.y) ? Vec(1,0,0) : up
                    let base = abs(dot(axis,v)) < abs(axis.z) ? v : forward
                    normal = normalize(cross(axis,cross(axis,base)))
                } else { normal = simd_quatf(from:tangent,to:axis).act(normal) }
                tangent = axis; binormal = cross(axis,normal)
            }
            let angle = tau*Float(i)/6, n = -cos(angle)*normal+sin(angle)*binormal
            return (p+n*radius,n)
        }
    }

    func brackets() {
        for (x,end) in [(Float(-1.619),back),(1.799,front)] {
            let s: Float = x < 0 ? -1 : 1, z = end.z
            var path = [Vec(x,2.043,0),Vec(x,2.275,0),Vec(x,2.56,z),Vec(x,2.75,z)]
            for i in 0...6 {
                let a = Float(i)*Float.pi/12
                path.append(Vec(x+s*0.13*(1-cos(a)),2.81+0.13*sin(a),z))
            }
            path += [Vec(x+s*0.19,2.94,z),end+Vec(s*0.094,0,0)]
            cord(path,0.022,gold,60)
            let fittings: [(Float,Float,Float,Int)] = [(2.064,0.056,0.086,ink),(2.11,0.051,0.018,gold),
                (2.177,0.034,0.12,wine),(2.248,0.039,0.024,brass),(2.262,0.04,0.008,light),
                (2.65,0.028,0.15,ink),(2.726,0.031,0.015,gold)]
            for (y,r,h,t) in fittings { ring(y,r,h,t,nil,12,x:x,z:y > 2.5 ? z : 0) }
            bead(Vec(x,2.065,0.048),0.018,light)
            bead(end+Vec(s*0.084,0,0),0.04,wine)
            for u in x > 0 ? [end.x,fu.x] : [end.x] {
                ring(2.94,0.035,0.064,brass,nil,12,x:u,z:z,angle:.pi/2)
                ring(2.94,0.036,0.026,light,nil,12,x:u,z:z,angle:.pi/2)
            }
        }
    }
    func lantern() {
        ring(-0.076,0.009,0.15,wine,nil,8)
        bead(Vec(0,-0.075,0),0.031,jade)
        for y: Float in [-0.049,-0.102] { ring(y,0.023,0.011,gold) }
        lanternPaper()
        for s: Float in [-1,1] {
            ring(-0.39+s*0.189,0.124,0.019,gold,nil,28)
            ring(-0.39+s*0.204,0.111,0.013,brass)
            ring(-0.39+s*0.22,0.091,0.024,wine)
            ring(-0.39+s*0.235,0.098,0.012,light)
            ring(-0.39+s*0.246,0.057,0.014,gold)
        }
    }
    private func lanternPaper() {
        // 十二道竹筋收紧灯纸。形变后重算法线，保留瓜棱边缘的反光。
        let start = vertices.count, first = indices.count
        var positions = [Vec](), folds = [Float]()
        grid(96,16,red) { i,j in
            let u = Float(i)/96, v = Float(j)/16, a = tau*(u-0.25), b = (v-0.5)*2.34
            let f = sin(u*12*Float.pi), fold = f*f*f*f*f*f
            let r = 0.266*cos(b)*(1-0.055*fold)
            let p = Vec(r*sin(a),0.205*sin(b)-0.39,r*cos(a))
            positions.append(p); folds.append(fold)
            return (p,.zero)
        }
        var normals = [Vec](repeating:.zero,count:positions.count)
        for i in stride(from:first,to:indices.count,by:3) {
            let a = Int(indices[i])-start, b = Int(indices[i+1])-start, c = Int(indices[i+2])-start
            let n = cross(positions[b]-positions[a],positions[c]-positions[a])
            normals[a] += n; normals[b] += n; normals[c] += n
        }
        for i in positions.indices {
            let u = Float(i%97)/96, v = Float(i/97)/16, glow = sin(.pi*v)*(1-0.52*folds[i])
            let color = Four(0.215+0.57*glow,0.004+0.027*glow*glow,0.009,0.06+0.51*glow)
            vertices[start+i] = FestVertex(positions[i],normalize(normals[i]),color,0.03,u*0.75,v)
        }
    }
    func fringe() {
        ring(-0.04,0.009,0.08,gold)
        bead(Vec(0,-0.055,0),0.036,jade)
        ring(-0.093,0.04,0.042,gold,0.028)
        ring(-0.112,0.044,0.008,light)
        ring(-0.194,0.052,0.162,red,0.031)
        for i in 0..<18 {
            let a = tau*Float(i)/18, n = Vec(sin(a),0,cos(a))
            cord([n*0.031-up*0.115,n*0.054+up*(-0.284+0.009*sin(4*a))],0.006,
                 i%6 == 0 ? gold : i%2 == 1 ? wine : red,1)
        }
    }
    func knot() {
        cord([.zero,Vec(0,-0.13,0)],0.011,wine,1)
        bead(Vec(0,-0.073,0),0.028,light)
        let loop = [Vec(0.085,-0.044,0.002),Vec(0.163,-0.057,0.007),Vec(0.192,0,0.005),
                    Vec(0.229,0.046,0.016),Vec(0.269,0,0.028),Vec(0.229,-0.046,0.018),
                    Vec(0.192,0,0.036),Vec(0.163,0.057,0.007),Vec(0.085,0.044,0.002)]
        let center = Vec(0,-0.35,0)
        for i in 0..<4 {
            let q = simd_quatf(angle:Float(i)*Float.pi/2,axis:forward)
            cord(loop.map { center+q.act($0) },0.014,red,32)
            bead(center+q.act(Vec(0.23,0,0.019)),0.023,gold)
            bead(center+q.act(Vec(0.124,0,0.048)),0.009,light)
        }
        let q = simd_quatf(angle:.pi/4,axis:forward), a = q.act(Vec(1,0,0)), b = q.act(up)
        let tiles: [(Float,Float,Float,Int)] = [(0.251,0.052,0.018,gold),(0.228,0.056,0.019,wine),(0.216,0,0.048,red)]
        for (w,h,z,tint) in tiles {
            let p = center+forward*z
            func face(_ n: Vec, _ x: Vec, _ y: Vec, _ d: Float) {
                grid(1,1,tint) { i,j in (p+n*(d/2)+x*(Float(i)-0.5)+y*(Float(j)-0.5),n) }
            }
            face(forward,a*w,b*w,h)
            if h > 0 {
                face(-forward,b*w,a*w,h)
                for s: Float in [-1,1] {
                    face(a*s,b*(w*s),forward*h,w); face(b*s,forward*h,a*(w*s),w)
                }
            } else {
                for i in (vertices.count-4)..<vertices.count {
                    var v = vertices[i]
                    v.u = 0.875+0.825*v.x; v.v = 0.5+3.3*(v.y+0.35)
                    v.metal = 38; v.a = 0.15
                    vertices[i] = v
                }
            }
        }
    }
    func hook() {
        cord([.zero,Vec(-0.046,0.004,0.334),Vec(-0.118,-0.041,0.632),Vec(-0.118,-0.146,0.722)],0.015,brass,12)
        bead(Vec(-0.118,-0.146,0.722),0.047,gold)
        bead(Vec(-0.118,-0.146,0.752),0.028,jade)
    }
    func charge() {
        ring(-0.03,0.008,0.06,light,nil,6)
        ring(-0.129,0.039,0.155,red,nil,12)
        for y: Float in [-0.068,-0.19] { ring(y,0.04,0.02,gold,nil,12) }
        ring(-0.129,0.04,0.009,light,nil,12)
        ring(-0.208,0.032,0.005,wine,nil,12)
    }
}

// 灯纸和福牌共用一张单通道烫金版。纸屑、烟和火星共用另一张小图。
private func gilding(_ c: CGContext) {
    c.setFillColor(gray:1,alpha:1); c.setStrokeColor(gray:1,alpha:1)
    func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
        c.fillEllipse(in:CGRect(x:x-r,y:y-r,width:2*r,height:2*r))
    }
    for i in 0..<12 {
        let x = CGFloat(i*64+32)
        c.fill(CGRect(x:x-1,y:0,width:2,height:256))
        for s: CGFloat in [-1,1] {
            c.saveGState(); c.translateBy(x:x,y:128); c.scaleBy(x:1,y:s)
            c.setLineWidth(2.3)
            c.move(to:CGPoint(x:-32,y:95))
            c.addCurve(to:CGPoint(x:0,y:72),control1:CGPoint(x:-12,y:95),control2:CGPoint(x:-12,y:72))
            c.addCurve(to:CGPoint(x:32,y:95),control1:CGPoint(x:12,y:72),control2:CGPoint(x:12,y:95))
            c.strokePath(); dot(0,64,3)
            c.fill(CGRect(x:-32,y:103,width:64,height:5)); c.restoreGState()
        }
    }
    for x: CGFloat in [192,576] {
        c.saveGState(); c.translateBy(x:x,y:128); c.scaleBy(x:1,y:1.35)
        c.addEllipse(in:CGRect(x:-57,y:-57,width:114,height:114)); c.clip()
        c.clear(CGRect(x:-60,y:-60,width:120,height:120)); dot(0,0,6)
        for _ in 0..<6 {
            c.rotate(by:.pi/3)
            c.move(to:CGPoint(x:0,y:10))
            c.addCurve(to:CGPoint(x:0,y:45),control1:CGPoint(x:15,y:20),control2:CGPoint(x:16,y:38))
            c.addCurve(to:CGPoint(x:0,y:10),control1:CGPoint(x:-16,y:38),control2:CGPoint(x:-15,y:20))
            c.fillPath(); c.clear(CGRect(x:-1.6,y:10,width:3.2,height:15)); dot(18,31,3)
        }
        c.setLineWidth(3); c.strokeEllipse(in:CGRect(x:-53,y:-53,width:106,height:106)); c.restoreGState()
    }
    seal(c)
}

private func seal(_ c: CGContext) {
    // 福是挂件图案，保留原字形。选择系统可用的宋体或苹方。
    var ch: UniChar = 0x798f, glyph: CGGlyph = 0
    for face in ["STSongti-SC-Black","PingFangSC-Semibold"] {
        let font = CTFontCreateWithName(face as CFString,137,nil)
        guard CTFontGetGlyphsForCharacters(font,&ch,&glyph,1),
              let path = CTFontCreatePathForGlyph(font,glyph,nil) else { continue }
        let rect = path.boundingBoxOfPath
        c.translateBy(x:896-rect.midX,y:134+rect.midY)
        c.scaleBy(x:1,y:-1)
        c.addPath(path); c.setLineWidth(3); c.drawPath(using:.fillStroke)
        break
    }
}

private func sprites(_ c: CGContext) {
    func color(_ rgb: Int, _ alpha: Int = 255) -> CGColor {
        CGColor(red:CGFloat(rgb>>16)/255,green:CGFloat((rgb>>8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:CGFloat(alpha)/255)
    }
    for (i,dark,mid,pale) in [(0,0xa95506,0xffc122,0xfff6a0),(1,0x92061b,0xf22219,0xff7944)] {
        c.saveGState(); c.translateBy(x:CGFloat(i*128),y:0)
        c.setFillColor(color(dark)); c.fill(CGRect(x:6,y:6,width:116,height:116))
        c.setFillColor(color(mid)); c.fill(CGRect(x:14,y:12,width:100,height:104))
        c.setFillColor(color(pale))
        c.addLines(between:[CGPoint(x:14,y:12),CGPoint(x:114,y:12),CGPoint(x:114,y:68),CGPoint(x:14,y:33)])
        c.fillPath(); c.fill(CGRect(x:14,y:33,width:7,height:81)); c.restoreGState()
    }
    func glow(_ x: CGFloat, _ stops: [CGFloat], _ colors: [CGColor]) {
        guard let gradient = CGGradient(colorsSpace:c.colorSpace,colors:colors as CFArray,locations:stops) else { return }
        let center = CGPoint(x:x,y:64)
        c.drawRadialGradient(gradient,startCenter:center,startRadius:0,endCenter:center,endRadius:62,options:[])
    }
    glow(320,[0,0.27,0.53,1],[color(0xffffff),color(0xfff390),color(0xff8a10,187),color(0xff3700,0)])
    glow(448,[0,0.55,1],[color(0xfff9ed,203),color(0xdad6cf,128),color(0x8e8290,0)])
    for x: CGFloat in [320,576] {
        for (r,fill) in [(CGFloat(61),0xff9908),(53,0xfffdd0)] {
            c.setFillColor(color(fill))
            for j in 0..<16 {
                let d = j%2 != 0 ? r*0.29 : j%4 != 0 ? r*0.64 : r, a = CGFloat(j)*CGFloat.pi/8
                let p = CGPoint(x:x+d*cos(a),y:64+d*sin(a))
                if j == 0 { c.move(to:p) } else { c.addLine(to:p) }
            }
            c.fillPath()
        }
    }
}

// 在 CPU 上生成缩略层。纸屑使用普通透明混合，上传前解除预乘。
private func atlas(_ device: MTLDevice, _ foil: Bool) throws -> MTLTexture {
    let channels = foil ? 1 : 4
    var w = foil ? 1024 : 640, h = foil ? 256 : 128
    let info = foil ? CGImageAlphaInfo.none : .premultipliedLast
    let space = foil ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
    let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:foil ? .r8Unorm : .rgba8Unorm,width:w,height:h,mipmapped:true)
    guard let texture = device.makeTexture(descriptor:desc),
          let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*channels,space:space,bitmapInfo:info.rawValue),
          let data = ctx.data else { throw Failure("新春纹理分配失败") }
    let p = data.assumingMemoryBound(to:UInt8.self)
    if foil { gilding(ctx) } else {
        sprites(ctx)
        for i in stride(from:0,to:w*h*4,by:4) where p[i+3] > 0 && p[i+3] < 255 {
            for j in i..<(i+3) { p[j] = UInt8(clamping:Int(p[j])*255/Int(p[i+3])) }
        }
    }
    for level in 0..<texture.mipmapLevelCount {
        texture.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:level,withBytes:p,bytesPerRow:w*channels)
        if w == 1 && h == 1 { break }
        let a = max(1,w/2), b = max(1,h/2), row = h > 1 ? w*channels : 0
        for y in 0..<b {
            for x in 0..<a {
                let src = (2*y*w+2*x)*channels, dst = (y*a+x)*channels
                for j in 0..<channels {
                    let i = src+j
                    let sum = Int(p[i])+Int(p[i+channels])+Int(p[i+row])+Int(p[i+row+channels])
                    p[dst+j] = UInt8((sum+2)/4)
                }
            }
        }
        w = a; h = b
    }
    return texture
}

private func smooth(_ x: Float, _ a: Float, _ b: Float) -> Float {
    let t = max(0,min(1,(x-a)/(b-a)))
    return t*t*(3-2*t)
}

private final class Sparks {
    enum Sprite: Int { case foil, paper, flash, smoke, spark }
    struct Particle {
        let type: Sprite, size, life, phase, spin, fall: Float
        var p: Vec, vx, vy: Float
        var age: Float = 0, rest: Float = 0

        // 落地的纸屑沿地面铺开，再慢慢消失。
        mutating func step(_ dt: Float, _ out: UnsafeMutablePointer<FestVertex>) -> Bool {
            age += dt
            var w = size, h = size, alpha: Float = 1, rx: Float = 0, ry: Float = 0, rz = phase
            if type == .foil || type == .paper {
                if rest == 0 {
                    vx *= exp(-1.6*dt)
                    vy = max(-fall,vy-dt*(type == .foil ? 4 : 9))
                    p.x += dt*(vx+0.51*sin(phase+3.8*age))
                    p.y += dt*vy
                    if type == .paper { p.z -= dt*1.8 }
                    if p.y <= 0.008 { p.y = 0.008; rest = age }
                }
                w *= type == .foil ? 0.55 : 0.7
                if rest > 0 { alpha = 1-smooth(age-rest,0.18,life); rx = -.pi/2 }
                else {
                    rx = 1.06*sin(spin*age+phase); ry = 0.74*cos(phase+age*4.4)
                    rz += age*spin*0.54
                }
            } else {
                let k = age/life
                p.x += dt*vx; p.y += dt*vy; alpha = 1-k
                if type == .smoke { w *= 0.36+k; h = w; alpha *= 0.58 }
                if type == .flash { w *= 0.61+k; h = w; rz += k*0.55; alpha = 1-k*k }
                if type == .spark { h *= 2.25; rz = atan2(-vx,vy) }
            }
            if alpha <= 0 { return false }
            let rotation = Matrix.rotate(rx,Vec(1,0,0)) * .rotate(ry,up) * .rotate(rz)
            for i in 0..<4 {
                let x = Float(i%2), y = Float(i/2)
                let v = rotation*Four((x-0.5)*w,(y-0.5)*h,0,0)
                out[i] = FestVertex(p+Vec(v.x,v.y,v.z),forward,Four(1,1,1,alpha),0,(Float(type.rawValue)+x)/5,y)
            }
            return true
        }
    }
    var live = [Particle]()
    var seed: UInt32 = 20270206
    func clear() { live.removeAll(keepingCapacity:true); seed = 20270206 }
    func rand() -> Float {
        seed = seed &* 1664525 &+ 1013904223
        return Float(seed)/4294967296
    }
    func spawn(_ type: Sprite, _ p: Vec, _ vx: Float, _ vy: Float, _ size: Float, _ life: Float) {
        guard live.count < limit else { return }
        live.append(Particle(type:type,size:size,life:life,phase:rand()*tau,spin:4+rand()*6,fall:2.22+rand()*1.07,
                             p:p,vx:vx,vy:vy))
    }
    func shower(_ seated: Bool) {
        let sign: Float = rand() > 0.5 ? 1 : -1
        let edge = seated || rand() < 0.52
        let span = rand()
        let x = sign*(seated ? 1.24+span*1.16 : edge ? 2.49+span*1.27 : span*2.48)
        let y = (seated ? 3.54 : 4.28)+rand()*0.56
        let z = edge && (seated || sign > 0) ? 0.18+rand()*0.4 : -1.5+rand()*0.65
        spawn(.foil,Vec(x,y,z),sign*rand()*0.42,-0.92,0.065+rand()*0.062,0.58+rand()*0.47)
    }
    func pop(_ p: Vec) {
        spawn(.flash,p+forward*0.07,0,0,0.444,0.118)
        for _ in 0..<2 { spawn(.smoke,p+forward*0.02,-0.17-rand()*0.55,0.5+rand()*0.5,0.41,0.46) }
        for i in 0..<6 {
            let a = (Float(i)+rand())*tau/6
            spawn(.spark,p+forward*0.07,1.45*cos(a)-0.58,2.2*sin(a),0.087,0.12+rand()*0.11)
        }
        for _ in 0..<7 {
            let a = rand()*tau
            spawn(.paper,p+forward*(rand()*0.23),-1.78+1.55*cos(a),0.7+2.5*sin(a),0.042+rand()*0.034,0.7+rand()*0.68)
        }
    }
    func step(_ dt: Float, _ buffer: MTLBuffer) -> Int {
        guard !live.isEmpty else { return 0 }
        let out = buffer.contents().assumingMemoryBound(to:FestVertex.self)
        var count = 0
        for i in live.indices {
            var p = live[i]
            if p.step(dt,out+count*4) { live[count] = p; count += 1 }
        }
        live.removeLast(live.count-count)
        return count*6
    }
}

private struct Pendulum {
    let pivot: Vec, size, rate: Float
    var angle: Float = 0, tail: Float = 0, v: Float = 0, w: Float = 0
    var arm = identity, silk = identity

    // 行进风阻和刹车惯性。车尾限位，避免扫到帽檐。
    mutating func step(_ dt: Float, _ time: Float, _ quiet: Bool, _ speed: Float, _ delta: Float, _ sway: Float, _ move: Float) {
        let rear = pivot == back, charm = pivot == fu, fringe = pivot != wick
        let wind: Float = quiet && charm ? 0 : 0.027*sin(time*2+rate)
        let gain: Float = rear ? 0.61 : 1
        let target = wind+gain*(-0.021*speed-2.8*sway+0.06*move*sin(time*9+rate))
        let bound: Float = rear ? 0.108 : fringe ? 0.225 : 0.128
        v -= 0.32*delta*gain; w -= 0.16*delta*gain
        var left = dt
        while left > 0 {
            let h = min(left,1/60)
            v += ((target-angle)*rate*rate-4.3*v)*h
            angle = max(-bound,min(bound,angle+v*h))
            if fringe {
                w += ((angle*0.63-tail)*160-5.7*w-7*v)*h
                let play: Float = rear ? 0.15 : 0.43
                tail = max(-play,min(play,tail+w*h))
            }
            left -= h
        }
        let spin: Float = fringe ? 0.26+wind*2.7 : 0
        arm = Matrix.move(pivot.x,pivot.y,pivot.z) * .rotate(spin,up) * .rotate(angle) * .scale(size,size,size)
        if fringe {
            let tilt = 0.08*sin(time*4+rate)*(quiet ? (charm ? 0 : 0.24) : 1)
            let scale: Float = charm ? 0.64 : 1
            silk = arm * .move(0,charm ? -0.6 : -0.64,0) * .rotate(tilt,Vec(1,0,0)) * .rotate(tail) * .scale(scale,scale,scale)
        }
    }
}

// 仅在打开新春版时创建。两盏灯、三束流苏和八枚鞭炮分别共享网格。
final class Festival {
    private enum Mode { case travel, enter, rest, sit, leave }
    private var mode = Mode.travel
    private let sparks = Sparks()
    private var hang = [Pendulum(pivot:back,size:0.81,rate:8.4),Pendulum(pivot:front,size:0.99,rate:7.7),
                        Pendulum(pivot:fu,size:0.96,rate:9.1),Pendulum(pivot:wick,size:1,rate:10.1)]
    private var elapsed = 0.0, next = 0.0, showered = 0, remaining = 8
    private var speed: Float = 0, lastX: Float?, hook: Float = 1
    private var charges = [Matrix](), buffers = [MTLBuffer]()
    private var ids = [Int]()
    private(set) var pieces = [Piece]()

    private func mesh(_ library: Library, _ texture: MTLTexture, sprites: Bool = false,
                      _ build: (Trim) -> Void) throws -> Piece {
        let part = Trim()
        build(part)
        let offset = part.vertices.count*60
        guard let buffer = library.device.makeBuffer(length:offset+2*part.indices.count,options:.storageModeShared)
        else { throw Failure("新春网格分配失败") }
        let bytes = buffer.contents()
        part.vertices.withUnsafeBytes { bytes.copyMemory(from:$0.baseAddress!,byteCount:$0.count) }
        part.indices.withUnsafeBytes { (bytes+offset).copyMemory(from:$0.baseAddress!,byteCount:$0.count) }
        var item = Piece(quad:buffer,matrix:identity,material:Material(),kind:sprites ? .confetti : .ornament,
                         order:sprites ? 12 : 0,fallback:library.white)
        item.geometry = .init(material:0,vertexOffset:0,vertexCount:part.vertices.count,indexOffset:offset,
                              indexCount:part.indices.count,indexSize:2,morphOffset:0,morphCount:0)
        item.maps[0] = texture
        item.double = sprites
        item.casts = !sprites
        return item
    }

    init(_ library: Library) throws {
        let leaf = try atlas(library.device,true)
        precondition(MemoryLayout<FestVertex>.stride == 60)
        let shell = try mesh(library,leaf) { $0.lantern() }, silk = try mesh(library,leaf) { $0.fringe() }
        pieces = [try mesh(library,leaf) { $0.brackets() },shell,silk,shell,silk,try mesh(library,leaf) { $0.knot() },silk,
                  try mesh(library,leaf) { $0.hook() },try mesh(library,leaf) { $0.ring(-0.5,0.012,1,wine,nil,8) }]
        var charge = try mesh(library,leaf) { $0.charge() }
        charge.casts = false
        for i in 0..<8 {
            let angle: Float = (i%2 == 0 ? 1 : -1)*(0.78+0.045*sin(3.1*Float(i)))
            let m = Matrix.move(0,-0.053-Float(i)*gap,0) * .rotate(-0.21,Vec(1,0,0)) * .rotate(angle)
            charges.append(m)
            pieces.append(charge)
        }
        try addPaper(library)
        for i in pieces.indices { pieces[i].object.finish.w = Float(i) }
        for i in hang.indices { hang[i].step(0,0,false,0,0,0,0) }
    }

    private func addPaper(_ library: Library) throws {
        let device = library.device
        var paper = try mesh(library,atlas(device,false),sprites:true) { part in
            for _ in 0..<limit { part.grid(1,1,red) { _,_ in (.zero,forward) } }
        }
        paper.drawCount = 0
        pieces.append(paper)
        buffers = [paper.buffer]
        for _ in 1..<3 {
            guard let b = device.makeBuffer(bytes:paper.buffer.contents(),length:paper.buffer.length,options:.storageModeShared)
            else { throw Failure("纸屑缓冲分配失败") }
            buffers.append(b)
        }
    }

    func enter() {
        guard mode != .enter else { return }
        sparks.clear(); mode = .enter; elapsed = 0; showered = 0; remaining = 8; hook = 1
    }
    func leave() {
        sparks.clear(); mode = .leave; remaining = 0; hook = 0
    }
    func sit() {
        guard mode != .sit else { return }
        leave(); mode = .sit; next = 1.38
    }

    private func advance(_ dt: Double, _ time: Double, _ world: Matrix, _ sway: Float, _ move: Float) {
        let x = world.columns.3.x
        let v = max(-8,min(8,(x-(lastX ?? x))/(Float(dt)*max(0.001,world.columns.0.x))))
        for i in hang.indices where i < 3 || remaining > 0 {
            hang[i].step(Float(dt),Float(time),mode == .sit,v,v-speed,sway,move)
        }
        speed = v; lastX = x
        if mode == .enter {
            elapsed += dt
            while showered < 62 && elapsed > 0.04+Double(showered)*0.014 {
                sparks.shower(false); showered += 1
            }
            while remaining > 0 && elapsed >= Double(9-remaining)*0.136 {
                remaining -= 1
                let p = hang[3].arm*charges[remaining]*Four(0,-0.132,0,1)
                sparks.pop(Vec(p.x,p.y,p.z))
            }
            if remaining == 0 {
                hook = 1-smooth(Float(elapsed-8*0.136),0,0.27)
                if hook <= 0.01 { mode = .rest; hook = 0 }
            }
        } else if mode == .sit {
            next -= dt
            if next <= 0 {
                for _ in 0..<3 { sparks.shower(true) }
                next = 5.5+Double(sparks.rand())*3
            }
        }
    }

    func update(dt: Double, time: Double, body: Matrix, root: Matrix, sway: Float, move: Float,
                slot: Int, pieces: inout [Piece]) {
        let step = min(0.1,max(0,dt))
        // 低帧率下仍按发射时刻推进，避免多束纸屑一起跳到下一帧。
        var world = root*body, count = 0
        let x = world.columns.3.x, from = lastX ?? x
        let n = max(1,Int(ceil(step*60-1e-7))), h = step/Double(n)
        for j in 1...n {
            world.columns.3.x = from+(x-from)*Float(j)/Float(n)
            if h > 0 { advance(h,time-Double(n-j)*h,world,sway,move) }
            else { lastX = x }
            count = sparks.step(Float(h),buffers[slot])
        }
        place(body,slot,count,&pieces)
    }

    private func place(_ body: Matrix, _ slot: Int, _ count: Int, _ pieces: inout [Piece]) {
        if ids.isEmpty {
            ids = pieces.indices.filter { pieces[$0].kind == .ornament || pieces[$0].kind == .confetti }
            ids.sort { pieces[$0].object.finish.w < pieces[$1].object.finish.w }
        }
        func put(_ i: Int, _ m: Matrix, _ visible: Bool = true) {
            pieces[ids[i]].object.model = body*m
            pieces[ids[i]].drawCount = visible ? nil : 0
        }
        put(0,identity)
        for i in 0..<3 {
            put(1+i*2,hang[i].arm)
            put(2+i*2,hang[i].silk)
        }
        put(7,Matrix.move(-1.619,2.063,0.036) * .scale(hook,hook,hook),hook > 0)
        let bunch = hang[3].arm, height = 0.055+Float(max(0,remaining-1))*gap
        put(8,bunch * .scale(1,height,1),remaining > 0)
        for i in charges.indices { put(9+i,bunch*charges[i],i < remaining) }
        let index = ids[17], buffer = buffers[slot]
        pieces[index].object.model = body
        pieces[index].buffer = buffer
        pieces[index].drawCount = count
    }
}
