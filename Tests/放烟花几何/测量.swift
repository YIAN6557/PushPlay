// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import simd

// 和晃晕的量法一样：离线按蒙皮、形变和掌骨重算顶点，车面从前、上两个方向栅格化，误差约半格。
private struct Mesh {
    let model: Model, bytes: Data
    init(_ name: String) throws {
        let url = URL(fileURLWithPath:"Data/"+name)
        model = try JSONDecoder().decode(Model.self,from:Data(contentsOf:url.appendingPathExtension("json")))
        bytes = try Data(contentsOf:url.appendingPathExtension("bin"))
        try model.validate(name,length:bytes.count)
    }
    func vertex(_ pos: Int) -> Vec {
        bytes.withUnsafeBytes { p in
            Vec(p.load(fromByteOffset:pos,as:Float.self),p.load(fromByteOffset:pos+4,as:Float.self),
                p.load(fromByteOffset:pos+8,as:Float.self))
        }
    }
    func index(_ part: Model.Primitive, _ k: Int) -> Int {
        let offset = part.indexOffset+k*part.indexSize
        return bytes.withUnsafeBytes { p in
            part.indexSize == 4 ? Int(p.load(fromByteOffset:offset,as:UInt32.self)) :
                Int(p.load(fromByteOffset:offset,as:UInt16.self))
        }
    }
}

private struct Plane {
    let top: Bool
    private static let stride = 1400
    private var grid = [Float](repeating:-10,count:stride*620)
    init(_ top: Bool) { self.top = top }
    func project(_ a: Vec) -> Vec {
        Vec(200*a.x+700,top ? 200*a.z+300 : a.y*200,top ? a.y : a.z)
    }
    mutating func fill(_ p: Vec, _ q: Vec, _ r: Vec) {
        let a = project(p), b = project(q), c = project(r)
        let u = b-a, v = c-a, det = u.x*v.y-u.y*v.x
        guard abs(det) > 0.000001 else { return }
        let x0 = max(0,Int(ceil(min(a.x,b.x,c.x)))), x1 = min(1399,Int(floor(max(a.x,b.x,c.x))))
        let y0 = max(0,Int(ceil(min(a.y,b.y,c.y)))), y1 = min(619,Int(floor(max(a.y,b.y,c.y))))
        if x0 > x1 || y0 > y1 { return }
        for y in y0...y1 {
            for x in x0...x1 {
                let h = Float(x)-a.x, k = Float(y)-a.y
                let s = (h*v.y-k*v.x)/det, t = (k*u.x-h*u.y)/det
                if s < -0.0001 || t < -0.0001 || s+t > 1.0001 { continue }
                let i = y*Self.stride+x
                grid[i] = max(grid[i],a.z+s*u.z+t*v.z)
            }
        }
    }
    func depth(_ a: Vec) -> Float {
        let p = project(a), x = Int(p.x.rounded()), y = Int(p.y.rounded())
        if !(0..<1400).contains(x) || !(0..<620).contains(y) { return 99 }
        return p.z-grid[y*Self.stride+x]
    }
}

private struct Hull {
    var front = Plane(false), top = Plane(true)
    init(_ car: Mesh) {
        func visit(_ i: Int, _ parent: Matrix) {
            let n = car.model.nodes[i], world = parent*n.transform
            if let m = n.mesh {
                for r in car.model.meshes[m].primitives {
                    let points = (0..<r.vertexCount).map { actPoint(world,car.vertex(r.vertexOffset+60*$0)) }
                    for j in stride(from:0,to:r.indexCount,by:3) {
                        let a = points[car.index(r,j)], b = points[car.index(r,j+1)], c = points[car.index(r,j+2)]
                        top.fill(a,b,c)
                        front.fill(a,b,c)
                    }
                }
            }
            for child in n.children ?? [] { visit(child,world) }
        }
        for i in car.model.scenes[car.model.scene].nodes { visit(i,identity) }
    }
    func gap(_ p: Vec) -> Float {
        if p.z > 1.1 || p.y > 2.4 { return 9 }
        return max(front.depth(p),top.depth(p))
    }
}

private struct Skin {
    struct Point {
        let pos: Vec, group: Int
        let bones, weights: SIMD4<UInt8>
        let morph: [(Int,Vec)]
    }
    let names, targets: [String], bind: [Matrix]
    var points = [Point]()
    init(_ mesh: Mesh, paw: String? = nil) {
        if let paw {
            names = ["paw_"+paw]
            bind = [identity]
        } else {
            let skin = mesh.model.skins![0]
            names = skin.joints.map { mesh.model.nodes[$0].name }
            bind = skin.inverseBindMatrices.map { Matrix(columns:$0) }
        }
        let body = mesh.model.meshes[0]
        targets = body.extras!.targetNames!.map { key in paw.map { key+"_"+$0 } ?? key }
        mesh.bytes.withUnsafeBytes { b in
            for part in body.primitives {
                for i in 0..<part.vertexCount {
                    let p = part.vertexOffset+60*i
                    let bones = paw == nil ? b.load(fromByteOffset:p+44,as:SIMD4<UInt8>.self) : .zero
                    let weights = paw == nil ? b.load(fromByteOffset:p+48,as:SIMD4<UInt8>.self) : SIMD4<UInt8>(255,0,0,0)
                    let tag = Int(b.load(fromByteOffset:p+56,as:UInt32.self))
                    let morph: [(Int,Vec)] = (0..<(tag&255)).map { j in
                        let d = b.load(fromByteOffset:part.morphOffset+16*((tag>>8)+j),as:SIMD4<Float16>.self)
                        return (Int(d.w),Vec(Float(d.x),Float(d.y),Float(d.z)))
                    }
                    points.append(Point(pos:mesh.vertex(p),group:Int(bones.x),bones:bones,weights:weights,morph:morph))
                }
            }
        }
    }
    func scan(_ motion: Motion, _ hull: Hull, _ k: Int, _ result: inout [String:Mark]) {
        let m = zip(names,bind).map { (motion.joints[$0] ?? identity)*$1 }
        let weights = targets.map { motion.weights[$0] ?? 0 }
        let inverse = motion.body.inverse
        var ground = Array(repeating:Mark(),count:m.count), car = ground
        for p in points {
            var v = p.pos
            for (i,d) in p.morph { v += weights[i]*d }
            var w = Vec.zero
            for i in 0...3 where p.weights[i] != 0 {
                w += actPoint(m[Int(p.bones[i])],v)*(Float(p.weights[i])/255)
            }
            if w.y < ground[p.group].gap { ground[p.group] = Mark(w.y,k,w) }
            let g = hull.gap(actPoint(inverse,w))
            if g < car[p.group].gap { car[p.group] = Mark(g,k,w) }
        }
        for (label,rows) in [("地面",ground),("车",car)] {
            for (name,row) in zip(names,rows) {
                let key = label+name
                if row.gap < result[key,default:Mark()].gap { result[key] = row }
            }
        }
    }
}

private struct Mark {
    var gap: Float, frame: Int, pos: Vec
    init(_ g: Float = 99, _ f: Int = 0, _ p: Vec = .zero) { gap = g; frame = f; pos = p }
    var desc: String { String(format:"%.4f 第 %d 格 (%.3f, %.3f, %.3f)",gap,frame,pos.x,pos.y,pos.z) }
}

@main private enum Probe {
    // 筒身和香上取一圈点。筒高 0.82，最粗处半径约 0.24。
    static func props(_ p: ActProps?, _ planted: Matrix?, _ hull: Hull, _ inverse: Matrix, _ k: Int, _ result: inout [String:Mark]) {
        func mark(_ key: String, _ gap: Float, _ at: Vec) {
            if gap < result[key,default:Mark()].gap { result[key] = Mark(gap,k,at) }
        }
        if let m = p?.planted == false ? p?.barrel : planted {
            for j in 0..<24 {
                let a = Float(j)*Float.pi/12
                for y in [Float(0),0.41,0.82] {
                    let w = actPoint(m,Vec(0.24*cos(a),y,0.24*sin(a)))
                    mark("地面鞭炮",w.y,w)
                    mark("车鞭炮",hull.gap(actPoint(inverse,w)),w)
                }
            }
        }
        if let m = p?.incense {
            for j in 0...6 {
                let w = actPoint(m,Vec(0,0.66*Float(j)/6,0))
                mark("地面香",w.y,w)
                mark("车香",hull.gap(actPoint(inverse,w)),w)
            }
        }
    }

    static func main() throws {
        let hull = try Hull(Mesh("car")), paws = try Mesh("extra")
        let skins = try [Skin(Mesh("raccoon")),Skin(paws,paw:"L"),Skin(paws,paw:"R")]
        let detail = CommandLine.arguments.contains("detail")
        let fps = 60
        var total = 0
        for (label,side,seat) in [("坐着，鞭炮在左",Float(-1),true),("坐着，鞭炮在右",1,true),("站着选带",-1,false)] {
            let actor = Motion(seed:4387)
            var input = PerformanceInput(playing:seat), k = 0
            func step() {
                let beat = Double(k)/Double(fps)*1.6
                input.pulse = Pulse(beat:beat,bpm:96,low:0.56,level:0.67,energy:0.41,live:seat)
                actor.update(1/Double(fps),input)
                k += 1
            }
            if seat {
                actor.cue(.park)
                for _ in 0..<360 where !actor.settled { step() }
                for _ in 0..<130 { step() }
            } else {
                actor.cue(.enter)
                for _ in 0..<600 where !actor.settled { step() }
                actor.cue(.open)
                for _ in 0..<90 { step() }
                actor.cue(.browse)
                for _ in 0..<240 where !actor.standing { step() }
            }
            let plan = ActFirework.Plan(side:side,seat:seat,ground:Vec(side < 0 ? -5.85 : 6.3,0,0.9))
            actor.startFirework(plan)
            precondition(actor.fireworkTime != nil,label+" 没有开演")
            let planted = actMatrix(plan.ground)
            var marks = [String:Mark](), whole = [String:Mark](), j = 0
            // 落座前最后的起跳是原有动作，这里量到它交还为止。
            while actor.fireworkTime != nil {
                step(); j += 1
                precondition(j < 20*fps,label+" 没有演完")
                var now = [String:Mark]()
                for skin in skins { skin.scan(actor,hull,j,&now) }
                // 站着版开头和结尾手握在车把上，这几格不量手和前臂对车。
                if !seat, (actor.fireworkTime ?? 99) < ActFirework.sidestep || actor.fireworkLeaving || actor.fireworkTime == nil {
                    for part in ["paw","cloth_cuff","armF"] { for side in ["_L","_R"] { now["车"+part+side] = nil } }
                }
                for (key,row) in now where row.gap < marks[key,default:Mark()].gap { marks[key] = row }
                let p = actor.props
                let down = p?.planted == true && (actor.fireworkTime ?? 99) < plan.joy+1.2
                props(p,down ? planted : nil,hull,actor.body.inverse,j,&marks)
                if j%15 == 0 {
                    if detail {
                        print(label,j,marks.filter { $0.value.gap < -0.003 }.map { $0.key+" "+$0.value.desc }.sorted().joined(separator:"，"))
                    }
                    for (key,row) in marks where row.gap < whole[key,default:Mark()].gap { whole[key] = row }
                    marks = [:]
                }
            }
            for (key,row) in marks where row.gap < whole[key,default:Mark()].gap { whole[key] = row }
            for key in whole.keys.sorted() where whole[key]!.gap < 0.03 { print(label,key,whole[key]!.desc) }
            let parts = ["foot_L","foot_R","paw_L","paw_R","sway_tail_5","head","brim","sway_bag","hip"]
            for name in ["地面","车"] {
                for part in parts where whole[name+part] == nil { print("漏测部位 "+part); exit(1) }
                if whole[name+"鞭炮"] == nil || whole[name+"香"] == nil { print("漏测道具"); exit(1) }
            }
            // 优化编译不带断言的话，先打印再退出。
            var bad = whole.filter { $0.value.gap <= -0.003 }.map { label+" "+$0.key+" 穿插 "+$0.value.desc }.sorted()
            if whole["地面鞭炮"]!.gap >= 0.004 { bad.append(label+" 鞭炮没有落到地上") }
            if !bad.isEmpty {
                bad.forEach { print($0) }
                exit(1)
            }
            total += j
        }
        print("放烟花三种站位共 \(total) 帧，逐格检查身体、包、尾巴、手脚、鞭炮和香对车壳、轮子和地面")
    }
}
