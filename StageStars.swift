// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Metal
import simd

// 圆心跟着头，轨道始终朝上。甩头时沿切线飞走，最后一颗也要缩到零。
struct StageStars {
    let time, release: Float, center: Vec
    static let count = 5

    init?(_ motion: Motion) {
        guard let t = motion.dizzyTime, t > 0, t < 3.12, let head = motion.joints["head"] else { return nil }
        time = t
        release = motion.dizzyRelease
        var p = actPoint(head,Vec(0,0.54,0))
        p.y = min(4.94,p.y+1.33)
        center = p
    }

    func pose(_ index: Int) -> Matrix? {
        let delay = Float(index)*0.02, t = time-delay
        let grow = actRamp(0,0.15,t), fly = actUnit((t-2.8)/0.24)
        let phase = time*6.1 + 0.54*sin(time*3.3) + Float(index)*(2 * .pi/Float(Self.count)) + 1.4*(1-release)
        let x = cos(phase), z = sin(phase)
        let r = 0.12*(1+0.16*z)*grow*actRamp(1,0.24,fly)*release
        guard r > 0.002 else { return nil }
        let orbit = grow*(1+0.55*fly)
        // 前侧略抬，星尖经过倾斜的帽檐和耳朵时也留一线空隙。
        let y = 0.04*x-0.245*z+0.20*max(0,z*z*z)+0.41*actArc(fly)-0.24*(1-grow)
        let p = center+Vec(x*orbit-0.25*z*fly,y,z*0.83*orbit)
        let spin = -1.8*time+0.35*x+fly*1.5
        return actMatrix(p,actRot(-0.12+0.21*z,0.19+0.27*x,spin)) * .scale(r,r,r)
    }

    // 与 Geometry.metal 顶点布局一致。小件共用一份网格，折面只写一次。
    fileprivate struct Vertex {
        var x, y, z: Float
        var nx, ny, nz: Int16
        var nw: Int16 = 0, tx: UInt32 = 0, ty: UInt32 = 0
        var u: Float = 0, v: Float = 0
        var r, g, b, a: Float16
        var joints: UInt32 = 0, weights: UInt32 = 0, aux: UInt32 = 0, morph: UInt32 = 0
    }
    struct Mesh {
        fileprivate var vertices = [Vertex]()
        mutating func facet(_ a: Vec, _ b: Vec, _ c: Vec, _ tint: Vec) {
            let n = normalize(cross(b-a,c-a))*32767
            for p in [a,b,c] {
                vertices.append(Vertex(x:p.x,y:p.y,z:p.z,nx:Int16(n.x),ny:Int16(n.y),nz:Int16(n.z),
                                       r:Float16(tint.x),g:Float16(tint.y),b:Float16(tint.z),a:1))
            }
        }
        mutating func band(_ a: Vec, _ b: Vec, _ c: Vec, _ d: Vec, _ color: Vec) {
            facet(a,b,c,color); facet(c,d,a,color)
        }
        mutating func star() {
            for i in 0..<10 {
                func point(_ j: Int, _ r: Float, _ z: Float) -> Vec {
                    let t = Float(j)*Float.pi/5, k = j%2 == 0 ? r : r*0.485
                    return Vec(-sin(t)*k,cos(t)*k,z)
                }
                let a = point(i,1,0), b = point(i+1,1,0)
                let c = point(i+1,0.80,0.13), d = point(i,0.80,0.13)
                let side = Vec(0,0,-0.22)
                band(a+side,b+side,b,a,Vec(0.34,0.048,0.003))
                band(a,b,c,d,Vec(1.1,0.27,0.008))
                facet(d,c,Vec(0,0,0.31),i%2 == 0 ? Vec(1.6,1.02,0.11) : Vec(1.4,0.71,0.023))
            }
        }
    }

    static func piece(_ library: Library) throws -> Piece {
        var mesh = Mesh()
        #if STAR_SAMPLES
        if useReel { mesh.reel() } else { mesh.star() }
        #else
        mesh.star()
        #endif
        precondition(MemoryLayout<Vertex>.stride == 60)
        let n = mesh.vertices.count, offset = n*60
        guard let buffer = library.device.makeBuffer(length:offset+2*n,options:.storageModeShared)
        else { throw Failure("晕星网格分配失败") }
        let bytes = buffer.contents()
        mesh.vertices.withUnsafeBytes { bytes.copyMemory(from:$0.baseAddress!,byteCount:$0.count) }
        for i in 0..<n { bytes.storeBytes(of:UInt16(i),toByteOffset:offset+2*i,as:UInt16.self) }
        var m = Material()
        m.properties = Four(0.39,0.24,0,0)
        m.emission = Four(0.11,0.042,0,0.68)
        var item = Piece(quad:buffer,matrix:identity,material:m,kind:.biscuit,order:13,fallback:library.white)
        item.geometry = .init(material:0,vertexOffset:0,vertexCount:n,indexOffset:offset,indexCount:n,
                              indexSize:2,morphOffset:0,morphCount:0)
        item.double = false
        return item
    }
}
