// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Metal
import QuartzCore

struct View {
    let width, height: Int
    let center, camera: Four
    let close: Bool
    init(_ w: Int,_ h: Int, unit: Float, x: Float, y: Float, eye: Vec, close: Bool) {
        width = w
        height = h
        center = Four(x,y,2*unit/Float(w),2*unit/Float(h))
        camera = Four(eye,unit)
        self.close = close
    }
}

private struct EyeData {
    let sight, aperture, fold, action: Four
    init(_ eye: Eye) {
        sight = Four(eye.sight,eye.recess)
        aperture = eye.aperture
        fold = eye.fold
        action = Four(eye.lift,eye.press,eye.wide,eye.shut)
    }
}
private struct Frame {
    let camera, center, drift, lift, lip, grin: Four
    let left, right: EyeData
    let root: Matrix
    let stage: Four
}

// 不含场景、画布、模型或纹理。重复叫出时复用相同的着色程序。
struct Program {
    let device: MTLDevice
    let states: [MTLRenderPipelineState], depthStates: [MTLDepthStencilState]
    let outline, shrink: MTLRenderPipelineState
    init(_ directory: URL) throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsFamily(.apple7) else {
            throw Failure("未找到支持 ASTC 的 Apple 芯片和 Metal 设备")
        }
        self.device = device
        let shader = try Self.library(directory,device)
        states = try Self.pipelines(device,shader)
        let mask = MTLRenderPipelineDescriptor()
        mask.vertexFunction = shader.makeFunction(name:"outlineVertex")
        mask.fragmentFunction = shader.makeFunction(name:"outline")
        mask.colorAttachments[0].pixelFormat = .r8Uint
        outline = try device.makeRenderPipelineState(descriptor:mask)
        mask.fragmentFunction = shader.makeFunction(name:"shrink")
        mask.colorAttachments[0].pixelFormat = .bgra8Unorm
        shrink = try device.makeRenderPipelineState(descriptor:mask)
        depthStates = try [false,true].map { write in
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = .lessEqual
            d.isDepthWriteEnabled = write
            guard let state = device.makeDepthStencilState(descriptor:d) else { throw Failure("深度状态创建失败") }
            return state
        }
    }

    static func library(_ directory: URL, _ device: MTLDevice, fireworks: Bool = false) throws -> MTLLibrary {
        var files = ["Geometry","Light","Raccoon","Car","Surface"]
        if fireworks { files += ["FireworkProps","Firework"] }
        let source = try files.map { try String(contentsOf:directory.appendingPathComponent($0+".metal"),encoding:.utf8) }.joined(separator:"\n")
        let prefix = fireworks ? "#define FIREWORK 1\n" : ""
        return try device.makeLibrary(source:prefix+source,options:nil)
    }

    static func pipelines(_ device: MTLDevice, _ shader: MTLLibrary) throws -> [MTLRenderPipelineState] {
        // 一条深度管线，颜色分别为实心、普通透明和加色灯晕。
        try (0...3).map { mode in
            let d = MTLRenderPipelineDescriptor()
            d.depthAttachmentPixelFormat = .depth32Float
            d.vertexFunction = shader.makeFunction(name:mode == 0 ? "cast" : "pose")
            if mode != 0 {
                d.rasterSampleCount = 4
                d.fragmentFunction = shader.makeFunction(name:"surface")
                let a = d.colorAttachments[0]!
                a.pixelFormat = .bgra8Unorm
                a.isBlendingEnabled = mode > 1
                a.sourceRGBBlendFactor = .sourceAlpha
                a.sourceAlphaBlendFactor = .one
                a.destinationRGBBlendFactor = mode == 3 ? .one : .oneMinusSourceAlpha
                a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor:d)
        }
    }
}

final class Renderer {
    private(set) var view: View
    let device: MTLDevice, scene: Scene, compact: Bool, festive: Bool
    private let masks: [MTLTexture], outline, shrink: MTLRenderPipelineState
    private let high: MTLTexture?
    private let queue: MTLCommandQueue, shadow: MTLTexture, color: MTLTexture, depth: MTLTexture
    private let behind: MTLTexture, white: MTLTexture, states: [MTLRenderPipelineState], depthStates: [MTLDepthStencilState]
    private struct Batch {
        var pass: Int
        var slices = [(piece:Int, start:Int, count:Int)]()
        var first = true, last = false
    }
    private var batches = [Batch]()
    private var stars = Batch(pass:3,first:false,last:true)
    private static let groupSize = 4
    private let ring: [MTLBuffer]
    private var pending = [[MTLCommandBuffer]](repeating:[],count:3)
    private var index = 0
    #if FIREWORK_CHECK
    var submittedFrame: [MTLCommandBuffer] { pending[(index+2)%3] }
    #endif
    private(set) var frames = 0
    var fireworkPass: FireworkPass?
    let fine: Bool
    var firework: Firework.Sample? {
        didSet { if firework == nil { fireworkPass = nil } }
    }

    init(_ stage: Stage, view: View, program: Program, compact: Bool = false, car: Car? = nil, reuse: Scene? = nil,
         fine keep: Bool? = nil) throws {
        self.compact = compact
        festive = stage.festival
        let directory = stage.root
        let device = program.device
        self.device = device
        guard let queue = device.makeCommandQueue(maxCommandBufferCount:2) else { throw Failure("无法建立绘图队列") }
        self.queue = queue
        self.view = view
        // 在行程中重建画布时，按这一程最大的单位像素选图集。
        let unit = compact ? view.camera.w : view.camera.w / stage.motion.car.root.columns.0.x
        let library = try Library(directory.appendingPathComponent("Data"),device,view.close ? .infinity : unit)
        white = library.white
        states = program.states
        depthStates = program.depthStates
        // 点阵屏灯距约 0.02 单位。小于一个像素时，给小画布加倍采样。
        // 放烟花时画布临时变大，沿用原来的选择，车屏的观感不跟着变。
        let fine = keep ?? (unit < 52 && view.width*view.height <= 340000)
        self.fine = fine
        let w = view.width*(fine ? 2 : 1), h = view.height*(fine ? 2 : 1)
        func texture(_ samples: Int, _ format: MTLPixelFormat, size: (Int,Int)? = nil) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:size?.0 ?? w,height:size?.1 ?? h,mipmapped:false)
            d.textureType = samples == 1 ? .type2D : .type2DMultisample
            d.sampleCount = samples
            d.usage = samples == 1 ? [.renderTarget,.shaderRead] : .renderTarget
            d.storageMode = .private
            guard let t = device.makeTexture(descriptor:d) else { throw Failure("画布分配失败") }
            return t
        }
        shadow = try texture(1,.depth32Float,size:compact ? (768,1024) : (1536,1536))
        color = try texture(4,.bgra8Unorm)
        depth = try texture(4,.depth32Float)
        behind = try texture(1,.bgra8Unorm)
        high = fine ? try texture(1,.bgra8Unorm) : nil
        shrink = program.shrink
        outline = program.outline
        let mask = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.r8Uint,width:(view.width+7)/8,height:view.height,mipmapped:false)
        mask.storageMode = .shared
        mask.usage = .renderTarget
        masks = try (0..<3).map { _ in
            guard let m = device.makeTexture(descriptor:mask)
            else { throw Failure("点击区分配失败") }
            return m
        }
        if let reuse, reuse.motion === stage.motion, reuse.room.device === device,
           reuse.compact == compact, reuse.festive == stage.festival,
           reuse.smallAtlas == library.smallAtlas, reuse.car.smallLegend == library.smallLegend {
            scene = reuse
        } else {
            scene = try Scene(library,stage:stage,compact:compact,car:car)
        }
        let bytes = 4096+scene.pieces.count*Scene.stride
        ring = try (0..<3).map { _ in
            guard let buffer = device.makeBuffer(length:bytes,options:.storageModeShared)
            else { throw Failure("动态缓冲区分配失败") }
            return buffer
        }
        dividePasses()
    }

    // 每段只保留所需的顶点中间量，边界落在整三角形上。
    private func dividePasses() {
        for pass in 0...3 {
            var batch = Batch(pass:pass)
            // 阴影只输出位置，可以容纳更多顶点。分得太细会反复存取多采样画布。
            let limit = view.close ? Int.max : pass == 0 ? 960000 : 480000
            var space = limit
            for (i,item) in scene.pieces.enumerated() {
                if case .star = item.motion {
                    if pass == 3 { stars.slices.append((i,0,item.geometry.indexCount)) }
                    continue
                }
                if pass == 0 ? !item.casts : (pass == 1 ? item.order>=9 : pass == 2 ? item.order != 9 : item.order < 10) { continue }
                var first = 0
                while first < item.geometry.indexCount {
                    if space < 6 {
                        batches.append(batch)
                        batch = Batch(pass:pass,first:false)
                        space = limit
                    }
                    let left = item.geometry.indexCount-first
                    let count = min(left,space-space%6)
                    batch.slices.append((i,first,count))
                    space -= count
                    first += count
                }
            }
            batch.last = true
            batches.append(batch)
        }
    }

    // 同队列只等末组。主线程按提交顺序取首错，不把旧窗口的错误延迟交给新窗口。
    private func drain(_ slot: Int) -> Error? {
        guard let last = pending[slot].last else { return nil }
        last.waitUntilCompleted()
        defer { pending[slot].removeAll(keepingCapacity:true) }
        for command in pending[slot] where command.status != .completed {
            return command.error ?? Failure("绘图命令未完成")
        }
        return nil
    }

    @discardableResult
    func finish() -> Error? {
        var first: Error?
        for n in 0..<3 {
            if let error = drain((index+n)%3), first == nil { first = error }
        }
        if let first { NSLog("Metal 绘制失败，错误码 %ld",(first as NSError).code) }
        return first
    }

    // 只读 GPU 已交还的那一份，不在鼠标事件里等待显卡。
    func contains(_ x: Int, _ y: Int) -> Bool {
        guard x >= 0, y >= 0, x < view.width, y < view.height else { return false }
        for i in 1...3 {
            let slot = (index+3-i)%3
            if pending[slot].count * Self.groupSize >= batches.count,
               pending[slot].allSatisfy({ $0.status == .completed }) {
                var byte: UInt8 = 0
                masks[slot].getBytes(&byte,bytesPerRow:1,from:MTLRegionMake2D(x/8,y,1,1),mipmapLevel:0)
                return byte & (1 << (x%8)) != 0
            }
        }
        return false
    }

    @discardableResult
    func draw(_ stage: Stage, view: View, into target: MTLTexture, drawable: CAMetalDrawable? = nil,
              sync: Bool = false) throws -> MTLCommandBuffer {
        self.view = view
        let slot = index
        if let error = drain(slot) { throw error }
        guard var cmd = queue.makeCommandBuffer() else { throw Failure("无法提交画面") }
        if let firework {
            if fireworkPass == nil { fireworkPass = try FireworkPass(device,stage.root) }
            try fireworkPass?.update(firework,view,slot)
        }
        let data = ring[slot]
        try scene.update(stage,slot:slot,into:data,camera:Vec(view.camera.x,view.camera.y,view.camera.z))
        let motion = scene.motion
        var lip = motion.lip
        lip.y = scene.car.power
        let image = high ?? target
        var camera = view.camera
        if high != nil { camera.w *= 2 }
        var f = Frame(camera:camera,center:view.center,drift:motion.drift,lift:motion.lift,lip:lip,
                      grin:motion.grin,left:EyeData(motion.eyes[0]),right:EyeData(motion.eyes[1]),root:motion.joints[motion.profile.root] ?? identity,
                      stage:Four(motion.car.root.columns.0.x,Float(shadow.width),Float(shadow.height),Float(view.width)))
        // 编码中断时，已经提交的部分仍排在旧帧之后。
        index = (slot+1)%3
        let orbit = motion.dizzyTime != nil && stars.slices.contains { scene.draws($0.piece,shadow:false) }
        let sparks = firework != nil && fireworkPass != nil
        // 两层玻璃各读一次上层合成结果。中间保留四个样本，最后才交给窗口。
        for (number,batch) in batches.enumerated() {
            let encoder = try begin(batch,cmd,slot,image,&f,retain:orbit || sparks)
            encode(batch,encoder,data,slot)
            // 限制同时在途的几何量，避免驱动为整帧额外保留数百 MB。
            if (number+1)%Self.groupSize == 0 && number+1 < batches.count {
                cmd.commit()
                pending[slot].append(cmd)
                guard let next = queue.makeCommandBuffer() else { throw Failure("无法继续绘制") }
                cmd = next
            }
        }
        if let high { try filter(cmd,shrink,high,target) }
        try filter(cmd,outline,target,masks[slot])
        // 星星和火花在点击掩码完成后才画，透明处、星星和火花底下仍按原画面命中。
        if orbit || sparks {
            let e = try begin(stars,cmd,slot,image,&f)
            if sparks {
                e.setDepthStencilState(depthStates[0])
                fireworkPass?.draw(e,slot)
            }
            if orbit { encode(stars,e,data,slot) } else { e.endEncoding() }
            if let high { try filter(cmd,shrink,high,target) }
        }
        if let drawable, !sync { cmd.present(drawable) }
        cmd.commit()
        pending[slot].append(cmd)
        if let drawable, sync {
            cmd.waitUntilScheduled()
            drawable.present()
        }
        frames += 1
        return cmd
    }

    private func begin(_ batch: Batch, _ cmd: MTLCommandBuffer, _ slot: Int, _ image: MTLTexture,
                       _ f: inout Frame, retain: Bool = false) throws -> MTLRenderCommandEncoder {
        let data = ring[slot]
        let pass = batch.pass, cast = pass == 0
        let d = MTLRenderPassDescriptor()
        d.depthAttachment.texture = cast ? shadow : depth
        d.depthAttachment.loadAction = batch.first && pass < 2 ? .clear : .load
        d.depthAttachment.storeAction = pass == 3 && !retain && batch.last ? .dontCare : .store
        d.depthAttachment.clearDepth = 1
        if !cast {
            let a = d.colorAttachments[0]!
            a.texture = color
            if batch.last { a.resolveTexture = pass == 2 ? behind : image }
            a.loadAction = batch.first && pass == 1 ? .clear : .load
            a.storeAction = !batch.last ? .store : pass == 3 && !retain ? .multisampleResolve : .storeAndMultisampleResolve
            a.clearColor = MTLClearColorMake(0,0,0,0)
        }
        guard let e = cmd.makeRenderCommandEncoder(descriptor:d) else { throw Failure("无法建立渲染通道") }
        // 常规画面仍使用原来的常量和着色程序。
        if !cast, firework != nil, let light = fireworkPass?.light {
            var lit = (f,Four(light.position,light.intensity),Four(light.color,0))
            e.setVertexBytes(&lit,length:MemoryLayout.size(ofValue:lit),index:3)
            e.setFragmentBytes(&lit,length:MemoryLayout.size(ofValue:lit),index:3)
        } else {
            e.setVertexBytes(&f,length:MemoryLayout<Frame>.stride,index:3)
            if !cast { e.setFragmentBytes(&f,length:MemoryLayout<Frame>.stride,index:3) }
        }
        e.setVertexBuffer(data,offset:0,index:4)
        if !cast {
            e.setFragmentTexture(shadow,index:5)
            e.setFragmentTexture(pass == 3 ? behind : pass == 2 ? image : white,index:6)
            scene.car.bind(encoder:e,slot:slot)
        }
        return e
    }

    private func encode(_ batch: Batch, _ e: MTLRenderCommandEncoder, _ data: MTLBuffer, _ slot: Int) {
        let cast = batch.pass == 0, motion = scene.motion
        let states = cast || firework == nil ? self.states : (fireworkPass?.states ?? self.states)
        var lastMode = -1, lastDepth = -1, buffer: MTLBuffer?, lastMaterial: [MTLTexture] = []
        var carEnv: Bool?, mirror: Bool?, double: Bool?
        var vertex = -1, morph = -1
        for (i,start,count) in batch.slices {
            guard scene.draws(i,shadow:cast) else { continue }
            let item = scene.pieces[i]
            let n = min(count,(item.drawCount ?? item.geometry.indexCount)-start)
            if n <= 0 { continue }
            if item.kind == .cornea && motion.eyes[Int(item.object.finish.w)].shut >= 0.997 { continue }
            let mode = cast ? 0 : item.order == 7 ? 3 : item.blended ? 2 : 1
            let writes = cast || item.writes ? 1 : 0
            if mode != lastMode { e.setRenderPipelineState(states[mode]); lastMode = mode }
            if writes != lastDepth { e.setDepthStencilState(depthStates[writes]); lastDepth = writes }
            if mirror != item.mirrored {
                e.setFrontFacing(item.mirrored ? .clockwise : .counterClockwise)
                mirror = item.mirrored
            }
            if double != item.double {
                e.setCullMode(item.double ? .none : cast ? .front : .back)
                double = item.double
            }
            let g = item.geometry, offset = 4096+i*Scene.stride
            // 第一次直接绑定有效偏移，后续只移动有变化的指针。
            if buffer == nil {
                e.setVertexBuffer(data,offset:offset,index:2)
                e.setVertexBuffer(data,offset:offset+176,index:5)
                if !cast { e.setFragmentBuffer(data,offset:offset,index:2) }
            } else {
                e.setVertexBufferOffset(offset,index:2)
                e.setVertexBufferOffset(offset+176,index:5)
                if !cast { e.setFragmentBufferOffset(offset,index:2) }
            }
            if buffer !== item.buffer {
                buffer = item.buffer
                e.setVertexBuffer(buffer,offset:g.vertexOffset,index:0)
                e.setVertexBuffer(buffer,offset:g.morphOffset,index:1)
            } else {
                if vertex != g.vertexOffset { e.setVertexBufferOffset(g.vertexOffset,index:0) }
                if morph != g.morphOffset { e.setVertexBufferOffset(g.morphOffset,index:1) }
            }
            vertex = g.vertexOffset
            morph = g.morphOffset
            if !cast {
                if carEnv != item.onCar {
                    e.setFragmentTexture(item.onCar ? scene.metal : scene.room,index:4)
                    carEnv = item.onCar
                }
                for j in 0..<4 where lastMaterial.isEmpty || lastMaterial[j] !== item.maps[j] {
                    e.setFragmentTexture(item.maps[j],index:j)
                }
                lastMaterial = item.maps
            }
            e.drawIndexedPrimitives(type:.triangle,indexCount:n,indexType:g.indexSize == 2 ? .uint16 : .uint32,
                                    indexBuffer:item.buffer,indexBufferOffset:g.indexOffset+start*g.indexSize)
        }
        if batch.last, let firework, let pass = fireworkPass {
            if batch.pass == 1 {
                e.setDepthStencilState(depthStates[1])
                e.setFragmentTexture(scene.metal,index:4)
                pass.drawProps(e,firework)
            }
        }
        e.endEncoding()
    }

    private func filter(_ cmd: MTLCommandBuffer, _ state: MTLRenderPipelineState, _ source: MTLTexture, _ output: MTLTexture) throws {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = output
        d.colorAttachments[0].loadAction = .dontCare
        d.colorAttachments[0].storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor:d) else { throw Failure("无法合成画面") }
        e.setRenderPipelineState(state)
        e.setFragmentTexture(source,index:0)
        e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        e.endEncoding()
    }
}
