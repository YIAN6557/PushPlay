// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Metal
import simd

// 与 Geometry.metal 共用布局。每个物体独占一个常量区，三帧轮换。
enum Kind: Int { case car, tape, paper, cloth, fur, paw, lid, cornea, ground, biscuit, pane, glow, ornament, confetti, tapeShade }
struct Object {
    var model = identity
    var material = Material()
    var finish = Four.zero, wind = Four.zero
}

struct Piece {
    enum Move {
        case still, body, fan, reel, cone(Int), joint(String), foot(String), star(Int), wheel, cover, door, tray(Float)
        case button(Int,Int), wire(Float), chain(Int), arm(Float,Float,Float), cassette(Int,TapePart)
    }
    enum TapePart { case plain, label, spine, roll, skin, resin, shade }
    var drawCount: Int?
    var geometry: Model.Primitive, buffer: MTLBuffer
    var maps: [MTLTexture]
    var object: Object, motion: Move, targets: [String]
    var kind: Kind, order: Int, double, casts, mirrored: Bool
    var blended: Bool { order > 0 }
    var writes: Bool { !blended || kind == .fur }
    var onCar: Bool { kind == .car || kind == .glow || kind == .pane }

    init(_ asset: Asset, _ p: Model.Primitive, _ matrix: Matrix, _ kind: Kind, _ move: Move) {
        let m = asset.model.materials[p.material], coat = m.extensions?["KHR_materials_clearcoat"]
        self.kind = kind
        object = Object(model: matrix, material: m.params,
                        finish: Four(coat?.clearcoatFactor ?? 0, coat?.clearcoatRoughnessFactor ?? 0, Float(kind.rawValue),0))
        maps = asset.maps(m)
        geometry = p
        buffer = asset.buffer
        motion = move
        order = m.alphaMode == "BLEND" ? 2 : 0
        double = m.doubleSided ?? false
        casts = order == 0
        mirrored = false
        targets = []
    }
    init(quad: MTLBuffer, matrix: Matrix, material: Material, kind: Kind, order: Int, fallback: MTLTexture) {
        geometry = .init(material: 0, vertexOffset: 0, vertexCount: 4, indexOffset: 240, indexCount: 6,
                         indexSize: 2, morphOffset: 0, morphCount: 0)
        buffer = quad
        maps = Array(repeating: fallback, count: 4)
        object = Object(model: matrix, material: material, finish: Four(0,0,Float(kind.rawValue),0))
        motion = kind == .glow ? .body : .still
        self.kind = kind
        self.order = order
        targets = []
        double = true
        mirrored = false
        casts = false
    }
}

final class Scene {
    // 只留未绑定动态纸签、关节矩阵和节日挂件的初始零件。
    struct Assets {
        weak var owner: Motion?
        let smallAtlas: Bool
        let room, metal: MTLTexture
        let skeleton: [(String,Matrix)]
        let pieces: [Piece]
    }
    let car: Car, motion: Motion, room, metal: MTLTexture
    let smallAtlas: Bool
    let skeleton: [(String,Matrix)]
    private(set) var pieces = [Piece]()

    let compact: Bool
    var festive: Bool { festival != nil }
    private let device: MTLDevice
    private var lastTime = 0.0, lastFlash = 0, previousCue = Stage.Step.idle
    private var previousX: Float?, chainX: Float?
    private var labels = [TapeLabel?](repeating:nil,count:7)
    private var tapes = [Matrix](repeating:identity,count:7)
    private var names = [TapeItem?](repeating:nil,count:7)
    private let festival: Festival?
    private var visible = [Bool](), shadows = [Bool]()
    func draws(_ index: Int, shadow: Bool) -> Bool {
        visible[index] && (!shadow || shadows[index])
    }

    init(_ library: Library, stage: Stage, compact: Bool, car existing: Car?) throws {
        self.compact = compact
        smallAtlas = library.smallAtlas
        device = library.device
        if let existing, existing.assets?.owner === stage.motion,
           existing.assets?.room.device === library.device {
            try existing.matchLegend(library)
            car = existing
        } else { car = try Car(library:library) }
        motion = stage.motion
        festival = try stage.festival ? Festival(library) : nil
        lastTime = stage.time
        lastFlash = stage.flash
        if let saved = car.assets, saved.smallAtlas == smallAtlas {
            room = saved.room; metal = saved.metal
            skeleton = saved.skeleton
            pieces = saved.pieces
        } else {
            car.assets = nil
            room = try library.decal("room")
            metal = try library.decal("car")
            let profile = motion.profile, actor = try Asset(profile.model,library)
            guard let skin = actor.model.skins?.first, !skin.joints.isEmpty else {
                throw Failure(profile.model + " 缺少骨架")
            }
            skeleton = zip(skin.joints,skin.inverseBindMatrices).map { (actor.model.nodes[$0.0].name, Matrix(columns:$0.1)) }
            vehicle(try Asset("car",library))
            cassette(try Asset("tape",library))
            try character(actor,Asset(profile.extra,library),library)
            try lighting(library)
            car.assets = Assets(owner:motion,smallAtlas:smallAtlas,room:room,metal:metal,skeleton:skeleton,pieces:pieces)
        }
        if let festival { pieces += festival.pieces }
        pieces.sort { $0.order < $1.order }
        var star = try StageStars.piece(library)
        for i in 0..<StageStars.count {
            star.motion = .star(i)
            pieces.append(star)
        }
        visible = Array(repeating:true,count:pieces.count)
        shadows = visible
    }

    // 固定零件保留装配坐标，活动件各自绕模型内的轴心动。
    private func vehicle(_ asset: Asset) {
        asset.walk { n, parents, world, mesh in
            let name = n.name
            var move = Piece.Move.body
            switch name {
            case "lid","glass_body": move = .cover
            case "drawer": move = .tray(1)
            case "slide": move = .tray(0.5)
            case "flap": move = .door
            case "fan": move = .fan
            case "btn_prev": move = .button(0,0)
            case "btn_play": move = .button(1,0)
            case "btn_next": move = .button(2,0)
            case "icon_pause": move = .button(1,1)
            case "icon_play": move = .button(1,-1)
            case "sway_bus": move = .wire(0.6)
            case "sway_loom": move = .wire(0.71)
            case "slider": move = .arm(0,0,0)
            case "jaw_front","jaw_back","wrist": move = .arm(1,1,name == "wrist" ? 0 : name == "jaw_front" ? -1 : 1)
            default:
                if name.hasPrefix("wheel_") { move = .wheel }
                else if name.hasPrefix("reel_") { move = .reel }
                else if let i = ["cone_bass","cone_mid","cone_high"].firstIndex(of:name) { move = .cone(i) }
                else if name.hasPrefix("link_"), let i = Int(name.dropFirst(5)) { move = .chain(i) }
                else if name.hasPrefix("lift_"), let i = Float(name.suffix(1)) { move = .arm(i/5,0,0) }
                else if name.hasPrefix("reach_"), let i = Float(name.suffix(1)) { move = .arm(1,i/5,0) }
            }
            let glass = name == "glass_body" || name == "glass_nose"
            for p in mesh.primitives {
                let material = asset.model.materials[p.material].name
                var item = Piece(asset,p,world,glass ? .pane : .car,move)
                car.prepare(node:name, ancestors:parents, material:material, params:&item.object.material)
                if name == "scope" || name == "screen" || name.hasPrefix("link_") { item.casts = false }
                if glass {
                    item.order = name == "glass_nose" ? 9 : 10
                    item.double = true
                    item.casts = false
                    item.object.wind = world.columns.3
                }
                pieces.append(item)
            }
        }
    }

    private func cassette(_ asset: Asset) {
        // 第七个实例独立留给抽屉，翻页期间不会改到仓里的字。
        for i in 0...6 {
            asset.walk { node, _, transform, mesh in
                let name = node.name
                for p in mesh.primitives {
                    let surface = asset.model.materials[p.material].name
                    let part: Piece.TapePart
                    switch name {
                    case "label": part = .label
                    case "spine": part = .spine
                    case "reel_L","reel_R","pack_L","pack_R": part = .roll
                    case "shell": part = surface == "skin" ? .skin : .resin
                    default: part = .plain
                    }
                    let paper = part == .label || part == .spine
                    var item = Piece(asset,p,transform,paper ? .paper : .tape,.cassette(i,part))
                    item.targets = mesh.extras?.targetNames ?? []
                    if paper {
                        item.object.material = Material(properties:Four(0.78,0,1,0))
                        item.casts = false
                    }
                    pieces.append(item)
                }
            }
        }
    }

    private func character(_ skin: Asset, _ parts: Asset, _ library: Library) throws {
        let profile = motion.profile, grain = try library.decal(profile.grain)
        guard skin.model.nodes.contains(where:{ $0.name == profile.coat && $0.mesh != nil }) else {
            throw Failure(profile.model + " 缺少外衣 " + profile.coat)
        }
        let names = Set(parts.model.nodes.filter { $0.mesh != nil }.map(\.name))
        let expected = [profile.leftPaw,profile.mirrored,profile.cookie] + ActRig.sides.flatMap {
            [profile.wristNode+$0, profile.lidNode+$0, profile.corneaNode+$0]
        }
        let materials = Set(parts.model.materials.map(\.name))
        for name in [profile.paw,profile.eyelids,profile.cornea] where !materials.contains(name) {
            throw Failure(profile.extra + " 缺少材质 " + name)
        }
        if let missing = expected.first(where:{ !names.contains($0) }) {
            throw Failure(profile.extra + " 缺少挂件 " + missing)
        }
        skin.walk { node, _, world, mesh in
            let coat = node.name == profile.coat
            for p in mesh.primitives {
                var item = Piece(skin,p,world,coat ? .fur : .cloth,.still)
                item.targets = mesh.extras?.targetNames ?? []
                if coat { item.order = 5; item.casts = false }
                pieces.append(item)
            }
        }
        try parts.walk { node, _, world, mesh in
            let right = node.name == profile.mirrored || node.name == profile.lidNode+"R" || node.name == profile.corneaNode+"R"
            for p in mesh.primitives {
                let type: Kind
                switch parts.model.materials[p.material].name {
                case profile.paw: type = .paw
                case profile.eyelids:
                    guard p.vertexCount == 72*22 else { throw Failure(profile.extra + " 眼睑网格规格错误") }
                    type = .lid
                case profile.cornea: type = .cornea
                default: type = .biscuit
                }
                var item = Piece(parts,p,world,type,.joint(node.name))
                item.object.finish.w = right ? 1 : 0
                item.mirrored = node.name == profile.mirrored
                if type == .paw {
                    item.maps[0] = grain
                    item.targets = (mesh.extras?.targetNames ?? []).map { $0 + (right ? "_R" : "_L") }
                }
                if type == .lid || type == .cornea { item.casts = false }
                pieces.append(item)
            }
        }
    }

    private func fillQuad(_ bytes: UnsafeMutableRawPointer) {
        memset(bytes,0,256)
        for i in 0..<4 {
            let b = bytes + 60*i, x = Float(i%2), y = Float(i/2)
            b.storeBytes(of: SIMD2(x-0.5,y-0.5), as: SIMD2<Float>.self)
            b.storeBytes(of: Int16.max,toByteOffset:16,as:Int16.self)
            b.storeBytes(of: SIMD2(x,y),toByteOffset:28,as:SIMD2<Float>.self)
        }
        for (i,j) in [0,1,2,1,3,2].enumerated() { bytes.storeBytes(of: UInt16(j), toByteOffset:240+2*i, as:UInt16.self) }
    }

    private func lighting(_ library: Library) throws {
        guard let buffer = library.device.makeBuffer(length: 256,options:.storageModeShared) else { throw Failure("灯片分配失败") }
        fillQuad(buffer.contents())
        func plane(_ x: Float,_ y: Float,_ z: Float,_ w: Float,_ h: Float,_ gain: Float) {
            var m = Material()
            let floor = y == 0
            if floor { m.base.w = gain }
            else {
                car.prepare(node:"glow",ancestors:[],material:"glow",params:&m)
                m.extra.w = gain
            }
            let rotation = floor ? Matrix.rotate(-.pi/2,Vec(1,0,0)) : identity
            let model = Matrix.move(x,max(0.001,y),z)*rotation * .scale(w,h,1)
            pieces.append(Piece(quad:buffer,matrix:model,material:m,kind:floor ? .ground : .glow,
                                order:floor ? 1 : gain == -1 ? 7 : 6,fallback:library.white))
        }
        plane(0.26,0,0,6.44,3.48,0.52)
        plane(0.68,0,-0.58,7.14,3.6,0.26)
        for x: Float in [-1.74,1.668] {
            for z: Float in [-0.55,0.55] {
                plane(x,0,z,1.26,1.08,0.56)
                plane(x,0,z,0.57,0.49,0.74)
            }
        }
        let profile = motion.profile, shadow = profile.trunkShadow
        for key in [profile.root,"foot_L","foot_R","hip"] {
            if key == profile.root { plane(0,0,0,shadow.x,shadow.y,0.18) }
            else if key == "hip" { plane(0,0,0,1.44,1.12,0.76) }
            else { plane(0,0,0,1.08,0.75,0.49) }
            pieces[pieces.count-1].motion = .foot(key)
        }
        for i in 0..<6 {
            var shade = Piece(quad:buffer,matrix:.scale(1.94,1.38,1),material:Material(),kind:.tapeShade,order:1,fallback:library.white)
            shade.motion = .cassette(i,.shade)
            pieces.append(shade)
        }
        plane(0.072,1.718,0.014,2.76,0.202,0.48)
        plane(0.072,0.782,0.21,2.76,0.39,0.67)
        plane(0.072,0.753,0.56,2.76,0.35,0.4)
        for p in [Vec(-0.463,1.529,0.034),Vec(0.564,1.699,0.015),Vec(1.385,1.557,-0.023),Vec(1.178,0.98,0.148)] {
            plane(p.x,p.y,p.z,0.19,0.13,-0.44)
        }
        let dots = [Four(1.798,0.992,0.45,0.225), Four(1.591,0.992,0.47,0.285),
                    Four(1.493,0.991,0.421,0.197), Four(1.335,0.987,0.358,0.139),
                    Four(-1.39,0.92,0.41,0.112), Four(-1.463,1.134,0.41,0.134), Four(-1.39,1.348,0.41,0.112)]
        for p in dots { plane(0.215+0.945*p.x,p.y,p.z,p.w*0.945,p.w,-1) }
    }

    // 每帧先写完全部姿态。阴影和颜色读取同一组矩阵与表情。
    static let stride = 384
    private func label(_ item: TapeItem?, _ i: Int) throws {
        let axis = tapes[i].columns.0
        let layout: TapeLabel.Layout = compact ? (abs(axis.y) > abs(axis.x) ? .compactRack : .compactFace) : .full
        let old = names[i]
        if old?.id == item?.id, (item == nil || labels[i]?.layout == layout), old?.kind == item?.kind, old?.cover === item?.cover,
           old?.name == item?.name, old?.artist == item?.artist { return }
        labels[i] = try item.map { try TapeLabel($0,device:device,layout:layout) }
        names[i] = item
    }

    // 拖链的折返点只走滑块的一半行程。
    private func link(_ i: Int, _ x: Float) -> Matrix {
        let r: Float = 0.06, turn = (0.173+x)*0.5+0.66
        let d = (1.32+Float.pi*r)*(Float(i)+0.5)/42
        let a = max(0,min(Float.pi,(d-turn+0.09)/r))
        let u = a == 0 ? 0.09+d : a < .pi ? turn+r*sin(a) : 2*turn-d-0.09+Float.pi*r
        return .move(u,1.816,-0.114-r*cos(a)) * .rotate(-a,Vec(0,1,0))
    }

    private func updateCar(_ stage: Stage, _ slot: Int, _ sway: Float) {
        let time = stage.time, dt = max(0,time-lastTime)
        lastTime = time
        let pulse = motion.pulse, pose = motion.car, body = motion.body
        car.playing = stage.playing; car.festival = stage.festival
        car.display = stage.display; car.lid = pose.lid; car.activeBay = stage.activeBay
        if lastFlash != stage.flash { lastFlash = stage.flash; car.pulse() }
        car.update(time:time,pulse:pulse,slot:slot)
        if let festival {
            if previousCue != stage.festivalCue {
                previousCue = stage.festivalCue
                switch previousCue {
                case .open: festival.enter()
                case .sit: festival.sit()
                case .park, .leave, .reopen: festival.leave()
                default: break
                }
            }
            let x = pose.root.columns.3.x
            let move = min(1,abs(x-(previousX ?? x))/max(0.001,Float(dt)*3))
            previousX = x
            festival.update(dt:dt,time:time,body:body,root:pose.root,sway:sway,move:move,slot:slot,pieces:&pieces)
        }
    }

    // 纸签只在内容、方向或占用情况变化时重新绑定。
    private func arrangeTape(_ i: Int, _ j: Int, _ part: Piece.TapePart, _ stage: Stage,
                             _ body: Matrix, _ o: inout Object) -> Bool {
        let item = pieces[i]
        guard let label = labels[j] else {
            if (part == .label || part == .spine) && item.maps[0] !== item.maps[1] {
                pieces[i].maps[0] = item.maps[1]; pieces[i].maps[3] = item.maps[1]
            }
            return false
        }
        let m = tapes[j]
        let original = j == 6 ? stage.deck : stage.positions[j]
        shadows[i] = original.columns.3.y < 3.1
        switch part {
        case .shade:
            if shadows[i] { return false }
            o.material.base.w = 0.31*StageTape.ease(original.columns.3.y,3.1,3.88)
            // 点选后抬升状态立即清零，盘体还在回缩。
            let zoom = stage.hoverZoom-1
            let h = stage.choice == j ? actUnit((simd_length(original.columns.0)/ActTransfer.showScale-1)/zoom) : stage.lifted[j]
            let s = 1/(1+zoom*h)
            o.model = .scale(s,s,s) * .move(-0.033-h*0.031,-0.078-h*0.245,-0.136-h*0.39) * o.model
        case .label,.spine:
            let rack = abs(m.columns.0.y) > abs(m.columns.0.x)
            let sheet = part == .spine ? label.spine : rack ? label.rack : label.face
            if item.maps[0] !== sheet {
                pieces[i].maps[0] = sheet; pieces[i].maps[3] = sheet
            }
            let glow: Float = part == .spine ? 0.37 : rack ? 0.025 : 0.34
            o.material.emission = Four(glow,glow,glow,0.69)
        case .skin: o.material.base = label.skin
        case .resin: o.material.base = label.resin
        case .roll: if j == 6 { o.model *= .rotate(stage.spin) }
        default: break
        }
        for (k,key) in item.targets.enumerated() { o.wind[k] = key == "wind_R" ? label.wind.y : label.wind.x }
        o.model = body * m * o.model
        return true
    }

    func update(_ stage: Stage, slot: Int, into data: MTLBuffer, camera: Vec) throws {
        guard data.length >= 4096, pieces.count <= (data.length-4096)/Self.stride,
              skeleton.count <= 4096/MemoryLayout<Matrix>.stride else { throw Failure("场景动态缓冲区过小") }
        let time = stage.time, pulse = motion.pulse, pose = motion.car, body = motion.body
        let sway = atan2(body.columns.0.y,body.columns.0.x)
        updateCar(stage,slot,sway)
        stage.presentation(&tapes,eye:actPoint(body.inverse,camera))
        for i in 0..<6 { try label(stage.available(i) ? stage.shelf[i] : nil,i) }
        try label(stage.loaded,6)
        let base = data.contents(), joints = motion.joints, weights = motion.weights
        let stars = StageStars(motion)
        let bones = base.assumingMemoryBound(to:Matrix.self)
        for (i,(key,bind)) in skeleton.enumerated() { bones[i] = (joints[key] ?? identity)*bind }
        let wrist = pose.claw.columns.3, travel = ActTransfer.travel*stage.drawer
        let levels = SIMD3(pulse.low,pulse.mid,pulse.high)
        let pauseIcon = stage.playing || stage.loadingSong
        let slide = chainX != wrist.x
        chainX = wrist.x
        for i in pieces.indices {
            let item = pieces[i]
            visible[i] = false
            var o = item.object
            switch item.motion {
            case .still: break
            case .body: o.model = body * o.model
            case .wheel: o.model *= .rotate(pose.wheels)
            case .fan: o.model = body * o.model * .rotate(stage.fan)
            case .cover: o.model = body * o.model * .rotate(-104*Float.pi/180*pose.lid,Vec(1,0,0))
            case .door: o.model = body * o.model * .rotate(-Float.pi/2*stage.flap,Vec(1,0,0))
            case .tray(let factor): o.model = body * .move(0,0,travel*factor) * o.model
            case .reel: o.model = body * .move(0,0,travel) * o.model * .rotate(stage.spin,Vec(0,1,0))
            case .wire(let factor): o.model = body * o.model * .rotate(sway*factor)
            case .chain(let j):
                if slide {
                    o.model = link(j,wrist.x)
                    pieces[i].object.model = o.model
                }
                o.model = body * o.model
            case .arm(let up,let out,let sign):
                let dz = (wrist.z-0.34)*out + sign*0.0178525*motion.grip
                o.model = body * .move(wrist.x-ActTransfer.home.x,(wrist.y-ActTransfer.home.y)*up,dz) * o.model
            case .button(let j,let icon):
                if icon != 0 && (icon > 0) != pauseIcon { continue }
                let k = min(1,max(0,(time-stage.buttonTime[j])/0.16))
                o.model = body * o.model * .move(0,0,-0.009*sin(Float(k)*Float.pi))
            case .cone(let k):
                let step = stage.playing ? car.mix*levels[k]*cos(pulse.beat*Double.pi*Double(4+2*k)) : 0
                o.model = body * o.model * .move(0,0,(0.023-0.006*Float(k))*Float(step))
            case .joint(let name):
                guard let m = joints[name] else { continue }
                o.model = m
            case .star(let j):
                guard let m = stars?.pose(j) else { continue }
                o.model = m
            case .foot(let name):
                guard let p = joints[name]?.columns.3 else { continue }
                // 跌坐时用髋部落点压一层短影，弹起、撑地时随高度减淡。
                if name == "hip" {
                    guard motion.dizzyTime != nil, p.y < 0.68 else { continue }
                    o.material.base.w *= actRamp(0.68,0.32,p.y)
                    o.model.columns.3 = Four(p.x,0.001,p.z,1)
                    break
                }
                let trunk = name == motion.profile.root, shadow = motion.profile.trunkShadow
                let alpha = trunk ? 2-(joints["hip"]?.columns.3.y ?? 2) : 1.33-2.5*p.y
                if alpha <= 0 { continue }
                o.material.base.w *= min(1,alpha)
                o.model.columns.3 = Four(p.x+(trunk ? shadow.z : 0),0.001,p.z+(trunk ? shadow.w : 0),1)
            case .cassette(let j,let part):
                if !arrangeTape(i,j,part,stage,body,&o) { continue }
            }
            visible[i] = true
            if item.onCar { car.animate(&o.material,time:time,pulse:pulse) }
            let start = base+4096+i*Scene.stride
            start.storeBytes(of:o,as:Object.self)
            if !item.targets.isEmpty && item.kind != .tape {
                for (k,key) in item.targets.enumerated() {
                    start.storeBytes(of:weights[key] ?? 0,toByteOffset:176+k*4,as:Float.self)
                }
            }
        }
    }
}

extension Stage {
    // 重用七盘的矩阵。只处理正在交叠的带壳，命中测试照用原来的位置。
    func presentation(_ tapes: inout [Matrix], eye: Vec) {
        var placed = 0, moving = 0
        func rank(_ i: Int) -> Float {
            if i == hover || i == choice { return 3 }
            if i == 6 { return 1 }
            return lifted[i] > 0.001 ? 1 + lifted[i] : 0
        }
        for i in 0...6 {
            tapes[i] = i == 6 ? deck : positions[i]
            guard tapes[i].columns.3.y > (step == .eject ? 0.9 : 2.2), i == 6 ? loaded != nil : available(i) else { continue }
            if rank(i) == 0 { placed |= 1 << i } else { moving |= 1 << i }
        }
        // 带壳尺寸向上取整。以眼点为中心做等比缩放，所有顶点投影保持原位。
        func extent(_ m: Matrix) -> Vec {
            let h = simd_abs(m.columns.0)*0.756 + simd_abs(m.columns.1)*0.484 + simd_abs(m.columns.2)*0.103
            return Vec(h.x,h.y,h.z)
        }
        while moving != 0 {
            var j = moving.trailingZeroBitCount
            for i in 0...6 where moving & (1 << i) != 0 && rank(i) < rank(j) { j = i }
            moving &= ~(1 << j)
            var m = tapes[j]
            // 急速划过多盘时，前移后再检查一次两侧，最多越过另外六盘。
            for _ in 0..<6 {
                let p = actPoint(m), h = extent(m), back = p.z-h.z
                var front = back
                for i in 0...6 where placed & (1 << i) != 0 {
                    let q = actPoint(tapes[i]), g = extent(tapes[i])
                    guard q.z+g.z > front, q.z-g.z < p.z+h.z else { continue }
                    let d = simd_abs(p-q)-h-g
                    if d.x < 0 && d.y < 0 { front = q.z+g.z+0.002 }
                }
                guard front > back && eye.z > front else { break }
                let s = (eye.z-front)/(eye.z-back)
                m.columns.0 *= s; m.columns.1 *= s; m.columns.2 *= s
                m.columns.3 = Four(p+(eye-p)*(1-s),1)
            }
            tapes[j] = m
            placed |= 1 << j
        }
    }
}
