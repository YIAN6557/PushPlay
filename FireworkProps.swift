// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Metal
import simd

// 截面沿 +y 旋转。引线保留圆截面和弧线参数，在顶点着色器里收短。
private struct PropMesh {
    private enum Finish: Int { case paper, foot, gold, clay, socket, fuse, bamboo, incense, ember }
    struct Vertex {
        let point, normal: Four
    }
    var vertices = [Vertex](), indices = [UInt16]()
    private mutating func turn(_ finish: Finish, _ profile: [(Float,Float)], sides: Int = 64, x: Float = 0) {
        let row = UInt16(sides+1)
        func direction(_ i: Int) -> SIMD2<Float> {
            let a = profile[i], b = profile[i+1]
            return normalize(SIMD2(b.1-a.1,a.0-b.0))
        }
        for (j,(radius,height)) in profile.enumerated() {
            let n = normalize(direction(max(0,j-1))+direction(min(j,profile.count-2)))
            let first = UInt16(vertices.count)
            for i in 0...sides {
                let angle = Float(i)*(2*Float.pi/Float(sides))
                let s = sin(angle), c = cos(angle)
                vertices.append(Vertex(point:Four(x+radius*s,height,radius*c,Float(finish.rawValue)),
                                       normal:Four(n.x*s,n.y,n.x*c,angle)))
                if i < sides && j > 0 {
                    let b = first+UInt16(i), a = b-row
                    if profile[j-1].0 > 0 { indices += [a,a+1,b] }
                    if radius > 0 { indices += [b,a+1,b+1] }
                }
            }
        }
    }

    mutating func barrel() {
        // 底托外翻，筒口的纸边朝里卷，塞子略低于卷边。
        turn(.foot,[(0,0),(0.222,0),(0.235,0.004),(0.241,0.013),(0.241,0.044),
                    (0.237,0.055),(0.224,0.061),(0.218,0.073),(0.208,0.074),(0,0.074)])
        turn(.paper,[(0.208,0.06),(0.214,0.07),(0.215,0.088),(0.215,0.786),
                     (0.214,0.806),(0.210,0.816),(0.202,0.82),(0.192,0.82),
                     (0.182,0.813),(0.179,0.805),(0.179,0.761)])
        turn(.clay,[(0.185,0.775),(0.168,0.790),(0.153,0.794),(0.070,0.795),(0,0.795)])
        turn(.socket,[(0.055,0.790),(0.049,0.803),(0.036,0.81),(0.025,0.813),(0,0.813)],sides:24,x:0.036)
        for y: Float in [0.103,0.746] {
            turn(.gold,[(0.214,y-0.034),(0.219,y-0.031),(0.221,y-0.026),
                        (0.221,y+0.026),(0.219,y+0.031),(0.214,y+0.034)])
        }
        turn(.gold,[(0.240,0.024),(0.242,0.026),(0.242,0.034),(0.240,0.036)])
    }

    mutating func fuse() {
        var rings = (0...26).map { (Float(0.021),Float($0)/26) }
        rings.append((0,1))
        turn(.fuse,rings,sides:12)
    }

    mutating func incense() {
        turn(.bamboo,[(0,0),(0.017,0),(0.018,0.004),(0.018,0.207)],sides:12)
        turn(.incense,[(0.016,0.153),(0.022,0.159),(0.023,0.172),
                       (0.023,0.586),(0.024,0.618),(0.021,0.627)],sides:16)
        turn(.ember,[(0.021,0.617),(0.026,0.627),(0.025,0.642),
                     (0.020,0.653),(0.011,0.659),(0,0.66)],sides:16)
    }
}

final class FireworkProps {
    // CPU 的火星挂点与 GPU 的弯曲引线共用三次曲线。
    private struct Curve {
        let a = Vec(0.036,0.810,0), b = Vec(0.042,0.666,0)
        let c = Vec(0.462,-0.414,0), d = Vec(-0.124,-0.050,0)
    }
    static func tip(_ fuse: Float) -> Vec {
        let t = min(1,max(0,1-fuse)), p = Curve()
        return p.a+t*(p.b+t*(p.c+t*p.d))
    }

    private struct Pose {
        var model: Matrix
        let curve = Curve()
        var parameters: Four
    }
    private let pipeline: MTLRenderPipelineState
    private let vertices, indices: MTLBuffer
    private let bodyCount, barrelCount, stickCount: Int

    init(_ device: MTLDevice, _ shader: MTLLibrary) throws {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = shader.makeFunction(name:"propVertex")
        d.fragmentFunction = shader.makeFunction(name:"propSurface")
        d.depthAttachmentPixelFormat = .depth32Float
        d.rasterSampleCount = 4
        let a = d.colorAttachments[0]!
        a.pixelFormat = .bgra8Unorm
        a.isBlendingEnabled = true
        a.sourceRGBBlendFactor = .sourceAlpha
        a.sourceAlphaBlendFactor = .one
        a.destinationRGBBlendFactor = .oneMinusSourceAlpha
        a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline = try device.makeRenderPipelineState(descriptor:d)
        var mesh = PropMesh()
        mesh.barrel()
        bodyCount = mesh.indices.count
        mesh.fuse()
        barrelCount = mesh.indices.count
        mesh.incense()
        stickCount = mesh.indices.count-barrelCount
        let size = MemoryLayout<PropMesh.Vertex>.stride*mesh.vertices.count
        guard let v = device.makeBuffer(bytes:mesh.vertices,length:size,options:.storageModeShared),
              let i = device.makeBuffer(bytes:mesh.indices,length:mesh.indices.count*2,options:.storageModeShared)
        else { throw Failure("烟花道具缓冲区分配失败") }
        vertices = v
        indices = i
    }

    func draw(_ encoder: MTLRenderCommandEncoder, barrel: Matrix?, incense: Matrix?, fuse: Float,
              opacity: Float, incenseOpacity: Float) {
        guard opacity > 0, barrel != nil || (incense != nil && incenseOpacity > 0) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFrontFacing(.counterClockwise)
        encoder.setCullMode(.back)
        encoder.setVertexBuffer(vertices,offset:0,index:0)
        func part(_ transform: Matrix, _ alpha: Float, _ first: Int, _ count: Int) {
            // 淡出时先用零透明度写最近一层深度，避免筒内壁透出或出现网点。
            for pass in (alpha < 1 ? 0 : 1)...1 {
                var pose = Pose(model:transform,parameters:Four(fuse,pass == 0 ? 0 : alpha,0,0))
                encoder.setVertexBytes(&pose,length:MemoryLayout<Pose>.stride,index:1)
                encoder.drawIndexedPrimitives(type:.triangle,indexCount:count,indexType:.uint16,
                                              indexBuffer:indices,indexBufferOffset:first*2)
            }
        }
        if let barrel { part(barrel,opacity,0,fuse >= 1 ? bodyCount : barrelCount) }
        if let incense, incenseOpacity > 0 { part(incense,opacity*incenseOpacity,barrelCount,stickCount) }
    }
}
