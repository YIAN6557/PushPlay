// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import Metal
import CoreText

final class Car {
    enum Panel: Equatable { case clock, text(String), song(String), greeting(String) }
    var display = Panel.clock, playing = false, festival = false, activeBay = -1
    var lid: Float = 0
    private(set) var power: Float = 0.17
    private(set) var mix = 0.0

    // 分区编号与 Car.metal 对应，颜色按 sRGB 存。
    private enum Zone: Int {
        case plain, shell, rim, alloy, drawer, flap, key, play, symbol, grip, pad, signal, navy, lip
        case wall, board, machined, rack, parts, core, flow, led, lamp, screen, scope, nose, pane, glow, bay, icon
    }
    private static let paint: [Zone: (color: Int, metal: Float, rough: Float)] = [
        .shell: (0xc7c8c9,0.70,0.402), .rim: (0xc5c6c7,0.72,0.409), .alloy: (0xffffff,0.81,0.32),
        .drawer: (0xa9abad,0.58,0.40), .flap: (0xb8bcbd,0.65,0.425), .key: (0x27292a,0.16,0.57),
        .play: (0xff4918,0.12,0.39), .symbol: (0xf4f2ef,0.09,0.55), .grip: (0x252527,0,0.69),
        .pad: (0x474849,0,0.89), .signal: (0xd73e12,0.22,0.38), .navy: (0x23262a,0.28,0.49),
        .lip: (0x424448,0.66,0.39)
    ]
    private static let gold: [Zone:Int] = [
        .shell: 0xc51918, .rim: 0xe4b56d, .alloy: 0xffcf7c, .drawer: 0xc7924c, .flap: 0xf0cc8b,
        .key: 0x381e1b, .play: 0xffbe48, .symbol: 0xffdb89, .icon: 0x521213, .grip: 0x40191b,
        .pad: 0x681c22, .signal: 0xecaf4c, .navy: 0x301a1c, .lip: 0xcf8a38
    ]
    private static let channels: [Float] = (0...255).map {
        let x = Float($0)/255
        return x <= 0.04045 ? x/12.92 : pow((x+0.055)/1.055,2.4)
    }
    private func rgb(_ hex: Int) -> Vec {
        let c = Self.channels
        return Vec(c[hex>>16 & 255],c[hex>>8 & 255],c[hex & 255])
    }
    func prepare(node: String, ancestors: [String], material: String, params m: inout Material) {
        let aux = ["interior","circuits","sway_bus","sway_loom"].contains(node) || ancestors.contains("interior")
        let button = node == "btn_prev" || node == "btn_next"
        var z = Zone.plain
        m.emission.w = 0.76
        m.extra.z = 1
        switch material {
        case "shell" where !aux:
            if node.hasPrefix("wheel_") { z = .rim }
            else if button { z = .key }
            else { z = node == "flap" ? .flap : node == "drawer" ? .drawer : .shell }
        case "navy" where !aux: z = button ? .symbol : .navy
        case "signal" where !aux: z = node == "btn_play" ? .play : .signal
        case "lip" where !aux: z = .lip
        case "pad": z = .pad
        case "grip": z = .grip
        case "alloy": z = .alloy
        case "machined": z = node == "interior" ? .wall : .machined
        case "parts" where node == "rack": z = .rack
        case "parts" where aux: z = .parts
        case "parts" where node.hasPrefix("icon_"): z = .icon
        case "lamp_board": z = .board
        case "quartz":
            m.base = Four(rgb(0xe9ebec),0.13)
            m.properties.x = 0.17
            m.properties.y = 0.10
        case "driver_fibre":
            m.base = Four(rgb(0x56585b),1)
            m.emission = Four(rgb(0x111111),0.76)
        case "sill", "standby":
            z = .lamp
            let sill = material == "sill", color = rgb(sill ? 0xfff9ef : 0xfffcf7)
            m.base = Four(color,1)
            m.extra.w = m.emission.x
            m.extra.y = sill ? 0xff971d : 0xffcc49
            m.emission = Four(color * m.extra.w,0.76)
        case "core":
            z = .core
            m.base = Four(rgb(0x0b0b0b),1)
            m.emission = Four(1,1,1,0.76)
        case "display": z = .screen
        case "scope": z = .scope
        case "glass_body": z = .pane
        case "glass_nose": z = .nose
        case "glow": z = .glow
        default:
            if let tint = ["lamp_pcb_ruby":0xe72612, "lamp_pcb_red":0xee4017,
                           "lamp_pcb_filament":0xff7b16, "lamp_pcb_amber":0xffc342][material] {
                z = .lamp
                // 这四只灯原色的红通道为 1，发光强度单独保留。
                m.extra.w = m.emission.x
                m.extra.y = Float(tint)
            }
            if material.hasPrefix("bay_"), let index = Int(material.dropFirst(4)), ActTransfer.rack.indices.contains(index) {
                z = .bay
                m.extra.y = Float(index)
            }
            if material.hasPrefix("flow_"), let i = Int(material.dropFirst(5)) {
                z = .flow
                m.extra.y = Float(i)
                m.emission = Four(rgb(0xfffdf9),0.76)
            }
            if let i = ["led_a","led_b","led_c","led_d"].firstIndex(of: material) {
                z = .led
                m.extra.y = Float(i)
                m.emission = Four(rgb([0xfdfdfb,0xfffdfb,0xff6627,0xf5f7ff][i]),0.76)
            }
        }
        if let p = Self.paint[z] {
            m.base = Four(rgb(p.color),1)
            m.properties = Four(p.rough,p.metal,z == .shell ? 0.46 : 0.75,m.properties.w)
            m.emission.w = 0.93
        }
        if (Zone.wall.rawValue...Zone.parts.rawValue).contains(z.rawValue) { m.emission.w = 0.79 }
        if z == .flow || z == .led { m.base = Four(rgb(0x242424),1) }
        m.extra.x = Float(z.rawValue)
    }

    private var previous: Double?, flash: Double?
    private var paintMix: Float = 0, paintFrom: Float = 0
    private var paintStart = 0.0, targetFestival = false
    func pulse() { flash = previous ?? 0 }

    // 车漆在线性光下渐变，灯色直接切换。途中反向从当前颜色接上。
    private func theme(_ time: Double) {
        let target: Float = festival ? 1 : 0
        if previous == nil { paintMix = target }
        if targetFestival != festival {
            targetFestival = festival
            paintFrom = paintMix
            paintStart = previous ?? time
        }
        if paintMix != target {
            let t = Float(min(1,max(0,(time-paintStart)/0.32)))
            paintMix = paintFrom + (target-paintFrom)*t*t*(3-2*t)
        }
    }

    // 每拍四段流光，装带、换曲时从头扫一次。
    private func blend(_ fallback: Double, _ live: Double) -> Double { fallback + (live-fallback)*mix }
    func animate(_ m: inout Material, time: Double, pulse p: Pulse) {
        guard let z = Zone(rawValue: Int(m.extra.x)) else { return }
        if paintMix > 0, let gold = Self.gold[z] {
            m.extra.w = paintMix
            m.base += (Four(rgb(gold),1)-m.base)*paintMix
            if z == .signal || z == .lip || z == .rim || z == .drawer {
                m.properties.y += (0.72-m.properties.y)*paintMix
            }
            return
        }
        if z == .bay {
            let active = Int(m.extra.y) == activeBay
            let color = rgb(festival ? (active ? 0xffce4e : 0xd62815) : (active ? 0xff551c : 0xfff8ec))
            m.base = Four(color,1)
            m.emission = Four(color * (active ? 5.6 : 0.34),0.76)
            return
        }
        if festival {
            switch z {
            case .core, .wall, .glow: m.extra.y = 1
            case .lamp:
                let color = rgb(Int(m.extra.y))
                m.base = Four(color,1)
                m.emission = Four(color*m.extra.w,0.76)
            case .flow: m.emission = Four(rgb(0xff982d),0.76)
            case .led: m.emission = Four(rgb([0xffebc6,0xfff5e9,0xff4020,0xffb847][Int(m.extra.y)]),0.76)
            default: break
            }
        }
        guard z == .board || z == .lamp || z == .core || z == .flow || z == .led || z == .glow else { return }
        let i = Double(m.extra.y), phase = p.beat * .pi
        let strength: Double
        switch z {
        case .core:
            let level = 0.85 + 2.55 * (0.7 * p.low + 0.3 * p.level)
            let open = min(1,max(0,Double(lid)*104*Double.pi/180/1.8))
            strength = (0.5 + 0.5*open) * blend(0.85,level)
        case .flow:
            if let flash, time-flash < 0.72 {
                let d = (time-flash)/0.72*10-1-i
                strength = 0.18 + 5.82*exp(-d*d)
            } else {
                let head = p.beat.truncatingRemainder(dividingBy: 2) * 4
                let d = (head-i+12).truncatingRemainder(dividingBy: 8)-4
                let sweep = 3.62*mix*sqrt(max(0,0.7*p.level + 0.3*p.high))
                strength = 0.18 + sweep*exp(-d*d)
            }
        case .led:
            let wave = cos(phase + i * .pi / 2)
            let band = SIMD4(p.low,p.mid,p.high,p.level)[Int(i)]
            strength = 0.55 + mix*(1.25 + 0.4*wave)*band
        default:
            let light = 2*p.level-1
            if z == .glow { strength = 0.55 * blend(0.94,1.17 + 0.24*light) }
            else { strength = blend(1,1.04 + (z == .board ? 0.04 : 0.19)*light) }
        }
        m.extra.z = Float(strength)
    }

    // 只跟当前显示的车走，收起就释放。不同画布各自生成纸签和阴影。
    var assets: Scene.Assets?
    private(set) var smallLegend: Bool
    private var legend: MTLTexture
    private let grit, board: MTLTexture
    private let screen, scope: Display
    private var trace = [Double](repeating: 0, count: 62)
    private var tick: Int?, minute: Int?
    private var clock = "", titleStart = 0.0, quietSlots = 0
    private var textOffsets = SIMD3<Int>(repeating:-1)
    private var shown: Panel?, line: TapeLabel.Line?, glyphs = [[Int]]()
    private var goldText = false

    init(library: Library) throws {
        let device = library.device
        smallLegend = library.smallLegend
        board = try library.decal("board")
        legend = try library.decal("legend")
        grit = try library.decal("grit")
        screen = try Display(device,150,23)
        scope = try Display(device,192,72)
        screen.canvas.translateBy(x:0,y:23)
        screen.canvas.scaleBy(x:1,y:-1)
        screen.canvas.setShouldSmoothFonts(true)
    }

    func matchLegend(_ library: Library) throws {
        if smallLegend == library.smallLegend { return }
        legend = try library.decal("legend")
        smallLegend = library.smallLegend
    }

    func bind(encoder: MTLRenderCommandEncoder, slot: Int) {
        encoder.setFragmentTextures([grit,board,legend,screen.maps[slot],scope.maps[slot]],range: 8..<13)
    }

    func update(time: Double, pulse p: Pulse, slot: Int) {
        let dt = max(0,time - (previous ?? time))
        theme(time)
        previous = time
        // 起音当帧响应，断流后 200 毫秒回到待机，暂停直接归位。
        mix = !playing || p.bars.count != 24 ? 0 : p.live ? 1 : max(0,mix-dt*5)
        if mix < 1e-6 { mix = 0 }
        let target = Float(0.17 + 0.64*mix*p.level)
        power += (target-power)*Float(1-exp(-dt*(target > power ? 20 : 7)))
        if mix > 0 || goldText != festival { quietSlots = 0 }
        drawScreen(time,p,slot)
        if mix == 0 {
            if quietSlots & (1 << slot) != 0 { return }
            quietSlots |= 1 << slot
        }
        drawScope(time,p)
        scope.upload(slot)
    }

    // 原版 13 行点阵，最低位是最左列。只在出现贺词时取用。
    private static let dots: [Character:[Int]] = [
        "新": [0x1808,0xa708,0x217f,0xa122,0x4114,0x1f7f,0xc908,0xa97f,0x2908,0x092a,0xe94a,0x0889,0x084c],
        "年": [0xe008,0x6ffc,0x4084,0x0082,0x8081,0xaffc,0x8084,0x6084,0x8084,0x1fff,0x0080,0xc080,0x0080],
        "快": [0x0104,0x6104,0x4fe4,0xc915,0xe925,0x0905,0x9ff4,0xa104,0xa284,0xc284,0x4444,0x8824,0x5014],
        "乐": [0x6e00,0x81fc,0x8004,0x8044,0x4042,0x4042,0xfffe,0x4040,0xa248,0x0444,0x8842,0x3041,0x4070]
    ]
    private func clockText() -> String {
        let now = Date(), stamp = Int(now.timeIntervalSince1970/60)
        if stamp != minute {
            let t = Calendar.current.dateComponents([.hour,.minute],from:now)
            clock = String(format:"%d:%02d",t.hour ?? 0,t.minute ?? 0)
            minute = stamp
        }
        return clock
    }

    private func prepareTitle(_ time: Double, _ song: Bool) {
        let value = display == .clock ? Panel.text(clockText()) : display
        if shown != value || goldText != festival {
            if shown != value { titleStart = time }
            shown = value
            goldText = festival
            textOffsets = .init(repeating:-1)
            let text: String
            glyphs = []
            switch value {
            case .clock: text = clockText()
            case .text(let s), .song(let s): text = s
            case .greeting(let s):
                text = s
                if s.count == 4 {
                    let chars = s.compactMap { Self.dots[$0] }
                    if chars.count == 4 { glyphs = chars }
                }
            }
            let ink = CGColor(red:1,green:festival ? 223/255 : 1,blue:festival ? 115/255 : 1,alpha:1)
            line = glyphs.isEmpty ? TapeLabel.Line(text,song ? 17 : 15,song,color:ink) : nil
        }
    }

    private func drawScreen(_ time: Double, _ p: Pulse, _ slot: Int) {
        let song: Bool
        if case .song = display { song = true } else { song = false }
        prepareTitle(time,song)
        let width = song ? 76 : glyphs.isEmpty ? 55 : 64
        let span = Int(ceil(line?.width ?? 0))+14, scrolling = span-14 > width-4
        var offset = 0
        if scrolling {
            // 每秒 16 列，滚完一轮在开头稍停。
            let hold = song ? 1.4 : 0.6
            let t = max(0,time-titleStart).truncatingRemainder(dividingBy:Double(span)/16+hold)
            offset = Int((max(0,t-hold)*16).rounded())
        }
        // 每个在途槽各记一列。带频谱的画面不能当作待机画面复用。
        if mix == 0 && textOffsets[slot] == offset { return }
        textOffsets[slot] = mix > 0 ? -1 : offset
        let c = screen.canvas
        if festival { c.setFillColor(red:37/255,green:14/255,blue:19/255,alpha:1) }
        else { c.setFillColor(red:18/255,green:19/255,blue:21/255,alpha:1) }
        c.fill(CGRect(x:0,y:0,width:150,height:23))
        if let line {
            c.saveGState()
            c.clip(to:CGRect(x:2,y:1,width:width-3,height:21))
            if scrolling {
                // 17 像素歌名比普通字高两行，基线向上移一格。
                for x in stride(from:3-offset,to:width,by:span) { line.draw(c,CGFloat(x),song ? 11 : 12) }
            } else { line.draw(c,(CGFloat(width)-line.width)/2,song ? 11 : 12) }
            c.restoreGState()
        } else {
            c.setFillColor(red:1,green:festival ? 223/255 : 1,blue:festival ? 115/255 : 1,alpha:1)
            for (i,rows) in glyphs.enumerated() {
                for (y,row) in rows.enumerated() {
                    for x in 0..<13 where row & (1 << x) != 0 {
                        c.fill(CGRect(x:3+15*i+x,y:5+y,width:1,height:1))
                    }
                }
            }
        }
        bars(c,p,width,song)
        screen.upload(slot)
    }

    private func bars(_ c: CGContext, _ p: Pulse, _ width: Int, _ song: Bool) {
        let columns = (148-width)/2
        for j in 0..<columns {
            var h = 2.0
            if mix < 1 && !song {
                let u = Double(2*j+2)/Double(148-width)
                h = 3 + 16*abs(0.51+0.32*cos(u*8))
            }
            if mix > 0 {
                let at = Double(j*23)/Double(columns-1), i = Int(at)
                let energy = p.bars[i] + (p.bars[min(23,i+1)]-p.bars[i])*(at-Double(i))
                h = blend(h,1+18*sqrt(min(1,max(0,energy))))
            }
            let height = Int(h.rounded()), x = width+2+2*j, base = Int(ceil(Double(height)*0.45))
            if festival { c.setFillColor(red:242/255,green:130/255,blue:64/255,alpha:1) }
            else { c.setFillColor(red:239/255,green:241/255,blue:244/255,alpha:1) }
            c.fill(CGRect(x:x,y:21-height,width:1,height:height))
            if festival { c.setFillColor(red:1,green:220/255,blue:108/255,alpha:1) }
            else { c.setFillColor(gray:1,alpha:1) }
            c.fill(CGRect(x:x,y:21-base,width:1,height:base))
        }
    }

    private func drawScope(_ time: Double, _ p: Pulse) {
        // 两帧之间补点，低电量降帧时也维持 60 点/秒。
        if mix > 0 {
            let now = Int((time*60).rounded()), last = trace.count-1, from = trace[last]
            let steps = min(last,now - (tick ?? now))
            if steps > 0 {
                for j in 0...last-steps { trace[j] = trace[j+steps] }
                for i in 1..<steps { trace[last-steps+i] = from + (p.level-from)*Double(i)/Double(steps) }
            }
            trace[last] = p.level
            tick = now
        } else if tick != nil {
            trace = Array(repeating: 0,count: trace.count)
            tick = nil
        }
        let c = scope.canvas
        c.setFillColor(red: 16/255,green: 23/255,blue: 27/255,alpha: 1)
        c.fill(CGRect(x: 0,y: 0,width: 192,height: 72))
        c.setStrokeColor(red: 74/255,green: 57/255,blue: 39/255,alpha: 1)
        c.setLineWidth(1)
        for i in stride(from: 0,to: 192,by: 12) {
            c.move(to: CGPoint(x: i,y: 0)); c.addLine(to: CGPoint(x: i,y: 72))
            if i <= 72 { c.move(to: CGPoint(x: 0,y: i)); c.addLine(to: CGPoint(x: 192,y: i)) }
        }
        c.strokePath()
        for x in stride(from: 4,to: 190,by: mix > 0 ? 3 : 1) {
            var y = 0.0
            if mix < 1 {
                let a = Double(x)*0.153
                y = 36 + 9*(sin(a)+0.48*sin(a*2.9))
            }
            if mix > 0 { y = blend(y,60-48*trace[(x-4)/3]) }
            let point = CGPoint(x: Double(x),y: 72-y)
            if x == 4 { c.move(to: point) } else { c.addLine(to: point) }
        }
        if festival { c.setStrokeColor(red:1,green:217/255,blue:106/255,alpha:1) }
        else { c.setStrokeColor(red:1,green:252/255,blue:244/255,alpha:1) }
        c.setLineWidth(4)
        c.setLineJoin(mix > 0 ? .round : .miter)
        c.strokePath()
    }

    // 仅更新两块小屏，按帧槽轮换，避免覆盖 GPU 正在读取的数据。
    private struct Display {
        let canvas: CGContext, maps: [MTLTexture]
        init(_ device: MTLDevice, _ w: Int, _ h: Int) throws {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb,width: w,height: h,mipmapped: true)
            guard let c = CGContext(data: nil,width: w,height: h,bitsPerComponent: 8,bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(),bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { throw Failure("无法绘制电显") }
            canvas = c
            maps = try (0..<3).map { _ in
                guard let t = device.makeTexture(descriptor: desc) else { throw Failure("无法建立电显纹理") }
                return t
            }
        }
        func upload(_ slot: Int) {
            TapeLabel.upload(canvas,to:maps[slot],opaque:true)
        }
    }
}
