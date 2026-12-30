// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import Metal
import simd

typealias Vec = SIMD3<Float>
typealias Four = SIMD4<Float>
typealias Matrix = simd_float4x4
let identity = matrix_identity_float4x4

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

extension Matrix {
    init(columns a: [Float]) {
        self.init(Four(a[0],a[1],a[2],a[3]), Four(a[4],a[5],a[6],a[7]),
                  Four(a[8],a[9],a[10],a[11]), Four(a[12],a[13],a[14],a[15]))
    }
    static func move(_ x: Float, _ y: Float, _ z: Float) -> Self {
        var m = identity
        m.columns.3 = Four(x,y,z,1)
        return m
    }
    static func rotate(_ angle: Float, _ axis: Vec = Vec(0,0,1)) -> Self {
        Matrix(simd_quatf(angle: angle, axis: axis))
    }
    static func scale(_ x: Float, _ y: Float, _ z: Float) -> Self {
        Matrix(diagonal: Four(x,y,z,1))
    }
}

struct Material {
    var base = Four(repeating: 1), emission = Four(0,0,0,0.69)
    var properties = Four(repeating: 1), extra = Four.zero
}

struct Model: Decodable {
    struct Roots: Decodable { let nodes: [Int] }
    struct Node: Decodable {
        let name: String, children: [Int]?, mesh, skin: Int?
        let translation, rotation, scale, matrix: [Float]?
        var transform: Matrix {
            if let matrix { return Matrix(columns: matrix) }
            var m = identity
            if let p = translation { m = .move(p[0],p[1],p[2]) }
            if let q = rotation { m *= Matrix(simd_quatf(ix: q[0], iy: q[1], iz: q[2], r: q[3])) }
            if let s = scale { m *= .scale(s[0],s[1],s[2]) }
            return m
        }
    }
    struct Mesh: Decodable {
        struct Extras: Decodable { let targetNames: [String]? }
        let primitives: [Primitive], extras: Extras?
        #if CHECK_MODELS
        let weights: [Float]?
        #endif
    }
    struct Primitive: Decodable {
        let material, vertexOffset, vertexCount, indexOffset, indexCount, indexSize, morphOffset, morphCount: Int
    }
    struct Skin: Decodable { let joints: [Int], inverseBindMatrices: [[Float]], skeleton: Int? }
    // 分块图集带 block，未压缩的贴花带 format。
    struct Image: Decodable {
        let width, height, offset, levels: Int, srgb: Bool
        let block: Int?, format: String?

        // 先限单边和层数，再按块扣除每一层，缩小载入时也检查跳过的层。
        func end(_ length: Int, compressed: Bool) -> Int? {
            guard (1...16384).contains(width), (1...16384).contains(height),
                  offset >= 0, offset <= length, offset % (compressed ? 16 : 4) == 0 else { return nil }
            let maxLevels = Int.bitWidth - max(width,height).leadingZeroBitCount
            let b = block ?? 1
            if compressed {
                guard (4...6).contains(b), levels > 0, levels <= maxLevels,
                      width < 1024 || (levels > 1 && height > 1) else { return nil }
            } else {
                guard b == 1, format == "rgba8" || format == "rgb9e5",
                      levels == 1 || levels == maxLevels else { return nil }
            }
            var w = width, h = height, pos = offset
            for _ in 0..<levels {
                let size = ((w+b-1)/b) * ((h+b-1)/b) * (compressed ? 16 : 4)
                guard size <= length-pos else { return nil }
                pos += size
                w = max(1,w/2)
                h = max(1,h/2)
            }
            return pos
        }
    }
    struct Texture: Decodable {
        let source: Int
        #if CHECK_MODELS
        let sampler: Int?
        #endif
    }
    struct Ref: Decodable { let index: Int, scale, strength: Float? }
    struct Surface: Decodable {
        struct Finish: Decodable {
            let baseColorFactor: [Float]?, roughnessFactor, metallicFactor: Float?
            let baseColorTexture, metallicRoughnessTexture: Ref?
        }
        struct Extension: Decodable {
            let clearcoatFactor, clearcoatRoughnessFactor, emissiveStrength: Float?
            #if CHECK_MODELS
            let specularTexture: Ref?
            #endif
        }
        let name: String, doubleSided: Bool?, alphaMode: String?, emissiveFactor: [Float]?
        let pbrMetallicRoughness: Finish?, normalTexture, occlusionTexture, emissiveTexture: Ref?
        let extensions: [String: Extension]?
        var params: Material {
            let p = pbrMetallicRoughness
            var m = Material()
            if let b = p?.baseColorFactor { m.base = Four(b) }
            if let e = emissiveFactor {
                let gain = extensions?["KHR_materials_emissive_strength"]?.emissiveStrength ?? 1
                m.emission = Four(Vec(e) * gain, 0.69)
            }
            m.properties = Four(p?.roughnessFactor ?? 1, p?.metallicFactor ?? 1,
                                normalTexture?.scale ?? 1, occlusionTexture.map { $0.strength ?? 1 } ?? 0)
            return m
        }
    }
    let vertexStride, morphStride, scene: Int, scenes: [Roots]
    let nodes: [Node], meshes: [Mesh], materials: [Surface], skins: [Skin]?
    let images: [Image]?, textures: [Texture]?
    #if CHECK_MODELS
    struct Sampler: Decodable {}
    let samplers: [Sampler]?
    #endif

    private func finite(_ value: Four) -> Bool {
        value.x.isFinite && value.y.isFinite && value.z.isFinite && value.w.isFinite
    }

    // 逐个节点核对父子关系。重复访问意味着父节点不唯一或有环。
    private func validGraph() -> Bool {
        guard scenes.indices.contains(scene), !nodes.isEmpty, !meshes.isEmpty else { return false }
        var pending = scenes[scene].nodes.map { ($0,identity) }
        var seen = [Bool](repeating:false,count:nodes.count)
        var used = [Bool](repeating:false,count:meshes.count)
        while let (i,parent) = pending.popLast() {
            guard nodes.indices.contains(i), !seen[i] else { return false }
            seen[i] = true
            let n = nodes[i]
            guard n.translation?.count ?? 3 == 3, n.scale?.count ?? 3 == 3,
                  n.rotation?.count ?? 4 == 4, n.matrix?.count ?? 16 == 16 else { return false }
            if let j = n.mesh {
                guard meshes.indices.contains(j) else { return false }
                used[j] = true
            }
            if let k = n.skin, skins?.indices.contains(k) != true { return false }
            // 各分量本身有限，相乘后仍可能溢出。
            let world = parent * n.transform
            for j in 0..<4 where !finite(world[j]) { return false }
            for child in n.children ?? [] { pending.append((child,world)) }
        }
        return !seen.contains(false) && !used.contains(false)
    }

    // 元数据在交给 Metal 前检查。顶点、索引和形变内容只在构建时扫描。
    func validate(_ name: String, length: Int) throws {
        guard vertexStride == 60, morphStride == 16, validGraph() else { throw Failure("模型结构无效 " + name) }
        if let skins {
            guard skins.count == 1, let s = skins.first,
                  (1...64).contains(s.joints.count), s.joints.count == s.inverseBindMatrices.count,
                  s.joints.allSatisfy(nodes.indices.contains), Set(s.joints).count == s.joints.count,
                  s.skeleton.map(nodes.indices.contains) != false,
                  s.inverseBindMatrices.allSatisfy({ $0.count == 16 && $0.allSatisfy(\.isFinite) }) else {
                throw Failure("模型骨架无效 " + name)
            }
        }
        let maps = textures ?? []
        for t in maps where images?.indices.contains(t.source) != true { throw Failure("模型图集无效 " + name) }
        for m in materials {
            let p = m.pbrMetallicRoughness
            let refs = [p?.baseColorTexture, p?.metallicRoughnessTexture, m.normalTexture, m.emissiveTexture, m.occlusionTexture]
            guard p?.baseColorFactor?.count ?? 4 == 4, m.emissiveFactor?.count ?? 3 == 3,
                  finite(m.params.emission),
                  refs.allSatisfy({ $0.map { maps.indices.contains($0.index) } != false }) else {
                throw Failure("模型材质无效 " + name)
            }
        }
        func fits(_ start: Int, _ count: Int, _ stride: Int, _ alignment: Int) -> Bool {
            start >= 0 && start < length && start % alignment == 0 && count >= 0 && count <= (length-start)/stride
        }
        for mesh in meshes {
            let targets = mesh.extras?.targetNames?.count ?? 0
            guard !mesh.primitives.isEmpty, targets <= (name == "tape" ? 4 : (384-176)/4) else {
                throw Failure("模型形变容量无效 " + name)
            }
            for p in mesh.primitives {
                guard materials.indices.contains(p.material), p.vertexCount > 0,
                      p.indexCount > 0, p.indexCount % 3 == 0, p.indexSize == 2 || p.indexSize == 4,
                      p.morphCount == 0 || targets > 0,
                      fits(p.vertexOffset,p.vertexCount,vertexStride,4),
                      fits(p.indexOffset,p.indexCount,p.indexSize,4),
                      fits(p.morphOffset,p.morphCount,morphStride,8) else { throw Failure("模型数据无效 " + name) }
            }
        }
    }
}

private func decodeModel<T: Decodable>(_ type: T.Type, at url: URL) throws -> T {
    do { return try JSONDecoder().decode(type,from:Data(contentsOf:url)) }
    catch { throw Failure("模型清单无效 " + url.lastPathComponent) }
}

final class Library {
    private let decals: [String:Model.Image], pixels: Data
    let path: URL, device: MTLDevice
    let white: MTLTexture
    let unit: Float
    var smallLegend: Bool { unit < 121 }
    var smallAtlas: Bool { unit < 210 }
    init(_ path: URL, _ device: MTLDevice, _ unit: Float) throws {
        self.unit = unit
        self.path = path
        self.device = device
        decals = try decodeModel([String:Model.Image].self,at:path.appendingPathComponent("decals.json"))
        do { pixels = try Data(contentsOf:path.appendingPathComponent("decals.bin"),options:.alwaysMapped) }
        catch { throw Failure("无法读取 decals.bin") }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        guard let blank = device.makeTexture(descriptor: desc) else { throw Failure("无法建立默认纹理") }
        var pixel = UInt32.max
        blank.replace(region: MTLRegionMake2D(0,0,1,1), mipmapLevel: 0, withBytes: &pixel, bytesPerRow: 4)
        white = blank
    }
    func read(_ name: String) throws -> Data {
        do { return try Data(contentsOf:path.appendingPathComponent(name),options:.mappedIfSafe) }
        catch { throw Failure("无法读取 " + name) }
    }
    func decal(_ name: String) throws -> MTLTexture {
        guard let map = decals[name], map.end(pixels.count,compressed:false) != nil else { throw Failure("纹理无效 " + name) }
        // 桌面翻板最宽约 204 像素，保留 1536 起的原有缩略层。特写仍读全图。
        let skip = name == "legend" && smallLegend && map.width >= 3072 && map.levels > 1
        let format: MTLPixelFormat = map.format == "rgb9e5" ? .rgb9e5Float : map.srgb ? .rgba8Unorm_srgb : .rgba8Unorm
        return try upload(map,pixels,format,skip:skip,name:name)
    }
    func compressed(_ image: Model.Image, _ data: Data) throws -> MTLTexture {
        guard image.end(data.count,compressed:true) != nil else { throw Failure("图集无效") }
        let format: MTLPixelFormat
        switch image.block {
        case 4: format = image.srgb ? .astc_4x4_srgb : .astc_4x4_ldr
        case 5: format = image.srgb ? .astc_5x5_srgb : .astc_5x5_ldr
        case 6: format = image.srgb ? .astc_6x6_srgb : .astc_6x6_ldr
        default: throw Failure("无法识别纹理分块")
        }
        return try upload(image,data,format,skip:smallAtlas && image.width >= 1024,name:"ASTC")
    }
    private func upload(_ image: Model.Image, _ data: Data, _ format: MTLPixelFormat, skip: Bool, name: String) throws -> MTLTexture {
        let first = skip ? 1 : 0, b = image.block ?? 1
        var w = image.width, h = image.height, offset = image.offset
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:w >> first,
                                                             height:max(1,h >> first),mipmapped:false)
        desc.mipmapLevelCount = image.levels-first
        guard let t = device.makeTexture(descriptor:desc) else { throw Failure("纹理分配失败 " + name) }
        data.withUnsafeBytes { bytes in
            for level in 0..<image.levels {
                let row = (w+b-1)/b * (b == 1 ? 4 : 16)
                if level >= first {
                    t.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:level-first,
                              withBytes:bytes.baseAddress!+offset,bytesPerRow:row)
                }
                offset += row*((h+b-1)/b)
                w = max(1,w/2)
                h = max(1,h/2)
            }
        }
        return t
    }
}

// 纹理、顶点和索引由各实例共用。加载结束便释放磁盘映射。
struct Asset {
    let model: Model, buffer: MTLBuffer, textures: [MTLTexture], fallback: MTLTexture
    init(_ name: String, _ library: Library) throws {
        let spec = try decodeModel(Model.self,at:library.path.appendingPathComponent(name + ".json"))
        let bytes = try library.read(name + ".bin")
        try spec.validate(name,length:bytes.count)
        guard !bytes.isEmpty, bytes.count <= library.device.maxBufferLength,
              let gpu = bytes.withUnsafeBytes({ library.device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) })
        else { throw Failure("模型缓冲区分配失败 " + name) }
        buffer = gpu
        model = spec
        fallback = library.white
        if let images = spec.images, !images.isEmpty {
            let map = try library.read(name + ".astc")
            do { textures = try images.map { try library.compressed($0,map) } }
            catch let error as Failure { throw Failure(error.description + " " + name) }
        } else { textures = [] }
    }
    func maps(_ m: Model.Surface) -> [MTLTexture] {
        let p = m.pbrMetallicRoughness
        return [p?.baseColorTexture, p?.metallicRoughnessTexture, m.normalTexture, m.emissiveTexture].map {
            guard let ref = $0, let keys = model.textures else { return fallback }
            return textures[keys[ref.index].source]
        }
    }
    func walk(_ visit: (Model.Node, [String], Matrix, Model.Mesh) throws -> Void) rethrows {
        // 保持原来的根节点顺序和深度优先顺序，深层模型不消耗调用栈。
        var stack = model.scenes[model.scene].nodes.sorted(by:>).map { ($0,[String](),identity) }
        while let (i,path,parent) = stack.popLast() {
            let n = model.nodes[i], matrix = parent * n.transform
            if let j = n.mesh { try visit(n, path, matrix, model.meshes[j]) }
            if let children = n.children {
                let next = path + [n.name]
                for child in children.reversed() { stack.append((child,next,matrix)) }
            }
        }
    }
}

#if CHECK_MODELS
// 独立的构建检查程序。逐段检查共享和填充，再按 Geometry.metal 的布局读取。
@main
private struct ModelCheck {
    static let profile = ActorProfile()

    struct Segment: Hashable {
        let start, end, stride: Int
        init(_ start: Int, _ end: Int, _ stride: Int) {
            self.start = start
            self.end = end
            self.stride = stride
        }
    }

    static func coverage(_ segments: Set<Segment>, data: Data, name: String) throws {
        var pos = 0
        for part in segments.sorted(by:{ $0.start < $1.start }) {
            // 只允许段间对齐填充。贴花保留原图集偏移，前缀也必须全零。
            let reserve = pos == 0 && name == "decals.bin"
            guard part.start >= pos, reserve || part.start-pos <= (16-pos%16)%16,
                  data[pos..<part.start].allSatisfy({ $0 == 0 }) else { throw Failure("数据段重叠或缺失 " + name) }
            pos = part.end
        }
        guard pos == data.count, pos > 0 else { throw Failure("数据长度不符 " + name) }
    }

    static func images(_ maps: [Model.Image], file: URL, compressed: Bool) throws {
        let data = try Data(contentsOf:file,options:.alwaysMapped)
        var segments = Set<Segment>()
        for map in maps {
            guard let end = map.end(data.count,compressed:compressed) else { throw Failure("纹理层级无效 " + file.lastPathComponent) }
            segments.insert(Segment(map.offset,end,map.block ?? 1))
        }
        try coverage(segments,data:data,name:file.lastPathComponent)
    }

    static func scan(_ p: Model.Primitive, bytes: UnsafeRawBufferPointer, joints: Int, targets: Int, name: String) throws {
        for j in 0..<p.indexCount {
            let pos = p.indexOffset + j*p.indexSize
            let i = p.indexSize == 2 ? Int(bytes.load(fromByteOffset:pos,as:UInt16.self))
                                     : Int(bytes.load(fromByteOffset:pos,as:UInt32.self))
            guard i < p.vertexCount else { throw Failure("索引越界 " + name) }
        }
        for j in 0..<p.vertexCount {
            let v = p.vertexOffset + 60*j
            for field in [0,4,8,28,32] {
                guard bytes.load(fromByteOffset:v+field,as:Float.self).isFinite else { throw Failure("顶点无效 " + name) }
            }
            for field in stride(from:36,to:44,by:2) {
                guard bytes.load(fromByteOffset:v+field,as:Float16.self).isFinite else { throw Failure("顶点颜色无效 " + name) }
            }
            if joints > 0 {
                var total = 0
                for k in 0...3 {
                    guard bytes[v+44+k] < joints else { throw Failure("骨骼越界 " + name) }
                    total += Int(bytes[v+48+k])
                }
                guard total == 255 else { throw Failure("蒙皮权重无效 " + name) }
            }
            let tag = Int(bytes.load(fromByteOffset:v+56,as:UInt32.self))
            guard tag & 255 == 0 || (tag >> 8) + (tag & 255) <= p.morphCount else { throw Failure("形变范围越界 " + name) }
        }
        for j in 0..<p.morphCount {
            let pos = p.morphOffset + 16*j
            for field in stride(from:0,to:16,by:2) {
                let x = bytes.load(fromByteOffset:pos+field,as:Float16.self)
                guard x.isFinite else { throw Failure("形变数据无效 " + name) }
                if field == 6, x < 0 || x >= Float16(targets) || x.rounded() != x { throw Failure("形变目标越界 " + name) }
            }
        }
    }

    static func check(_ name: String) throws {
        let base = URL(fileURLWithPath:"Data/" + name)
        if name == "decals" {
            let maps = try decodeModel([String:Model.Image].self,at:base.appendingPathExtension("json"))
            for key in ["room","car","board","legend","grit",profile.grain] where maps[key] == nil {
                throw Failure("decals 缺少贴花 " + key)
            }
            try images(Array(maps.values),file:base.appendingPathExtension("bin"),compressed:false)
            return
        }
        let model = try decodeModel(Model.self,at:base.appendingPathExtension("json"))
        let data = try Data(contentsOf:base.appendingPathExtension("bin"),options:.alwaysMapped)
        try model.validate(name,length:data.count)
        for t in model.textures ?? [] {
            if let i = t.sampler, model.samplers?.indices.contains(i) != true { throw Failure("采样器越界 " + name) }
        }
        for m in model.materials {
            if let i = m.extensions?["KHR_materials_specular"]?.specularTexture?.index,
               model.textures?.indices.contains(i) != true { throw Failure("镜面贴图越界 " + name) }
        }
        let joints = model.skins?.first?.joints.count ?? 0
        if name != "car" && name != "tape" && name != profile.extra {
            guard joints > 0, model.nodes.allSatisfy({ $0.mesh == nil || $0.skin == 0 }) else {
                throw Failure("角色缺少骨架 " + name)
            }
        }
        if name == profile.extra {
            guard model.images?.isEmpty != false else { throw Failure("附加件不能引用未打包的图集 " + name) }
            for key in [profile.paw, profile.eyelids, profile.cornea] where !model.materials.contains(where:{ $0.name == key }) {
                throw Failure("附加件缺少材质 " + name + " " + key)
            }
        } else {
            try images(model.images ?? [],file:base.appendingPathExtension("astc"),compressed:true)
        }
        var segments = Set<Segment>()
        try data.withUnsafeBytes { bytes in
            for mesh in model.meshes {
                let targets = mesh.extras?.targetNames?.count ?? 0
                if let weights = mesh.weights, weights.count != targets { throw Failure("形变默认值数量不符 " + name) }
                for p in mesh.primitives {
                    if name == profile.extra, model.materials[p.material].name == profile.eyelids, p.vertexCount != 72*22 {
                        throw Failure("眼睑顶点数无效 " + name)
                    }
                    segments.insert(Segment(p.vertexOffset,p.vertexOffset+p.vertexCount*60,60))
                    segments.insert(Segment(p.indexOffset,p.indexOffset+p.indexCount*p.indexSize,p.indexSize))
                    if p.morphCount > 0 { segments.insert(Segment(p.morphOffset,p.morphOffset+p.morphCount*16,16)) }
                    try scan(p,bytes:bytes,joints:joints,targets:targets,name:name)
                }
            }
        }
        try coverage(segments,data:data,name:name)
    }

    static func main() {
        for name in CommandLine.arguments.dropFirst() + ["car","tape",profile.extra,"decals"] {
            do { try check(name) }
            catch {
                let message = (error as? Failure)?.description ?? "无法检查模型 " + name
                FileHandle.standardError.write(Data((message+"\n").utf8))
                exit(1)
            }
        }
    }
}
#endif
