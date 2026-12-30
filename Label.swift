// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Accelerate
import CoreText
import Foundation
import Metal

// 翻页和封面到达时生成，随带壳一起回收。飞行中只换横、竖两张纸。
struct TapeLabel {
    let face, rack, spine: MTLTexture
    enum Layout { case full, compactFace, compactRack }
    let layout: Layout
    let skin, resin: Four
    let wind: SIMD2<Float>

    init(_ item: TapeItem, device: MTLDevice, layout: Layout = .full) throws {
        let palette = [0xff5222, 0x2876ff, 0xffca0b, 0x00d4a8, 0xff699d, 0x9356ff]
        let rolls: [SIMD2<Float>] = [.zero, .init(0.9805,0.987), .init(0.1192,0.1693),
                                     .init(0.7078,0.7845), .init(0.3299,0.4248), .init(0.5914,0.6846)]
        let key = Int(item.id.unicodeScalars.reduce(UInt32(7)) { $0 &* 31 &+ $1.value })
        let index = abs(key % palette.count)
        let art = item.cover.map(Self.thumbnail)
        let tint = art.flatMap(Self.pick) ?? palette[index]
        func rgb(_ hex: Int) -> Vec {
            let t = Self.linear
            return Vec(t[hex >> 16],t[hex >> 8 & 255],t[hex & 255]) / 65535
        }
        let color = rgb(tint)
        skin = Four(color + (rgb(0xfffaff)-color)*0.17,0.29)
        resin = Four(color + (Vec(repeating:1)-color)*0.033,1)
        wind = rolls[index]
        let paper = Paper(album: item.kind == .album, art: art, name: Paper.clean(item.name), note: Paper.clean(item.artist))
        // 停靠画布上盘体不翻转，横签、竖签只生成用得到的那张。
        self.layout = layout
        if layout != .full {
            face = try paper.sheet(device,width:256,upright:layout == .compactRack)
            rack = face
        } else {
            face = try paper.sheet(device,width:1024)
            rack = try paper.sheet(device,width:512,upright:true)
        }
        spine = try paper.sheet(device, width: layout == .full ? 768 : 192, edge: true)
    }

    private static func canvas(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data:nil, width:w, height:h, bitsPerComponent:8, bytesPerRow:0,
                  space:CGColorSpace(name:CGColorSpace.sRGB)!, bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    // 正面最多用到 188 像素，带脊还要用到正方形两侧各约一成。
    static func thumbnail(_ image: CGImage) -> CGImage {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        if w <= 240 && h <= 192 { return image }
        let scale = min(1,192/min(w,h))
        let sw = w*scale, sh = h*scale
        let tw = min(240,Int(sw.rounded())), th = min(192,Int(sh.rounded()))
        guard let c = canvas(tw,th) else { return image }
        c.interpolationQuality = .high
        c.draw(image,in:CGRect(x:(CGFloat(tw)-sw)/2,y:(CGFloat(th)-sh)/2,width:sw,height:sh))
        return c.makeImage() ?? image
    }

    // 按出现次数和色差选主色，灰阶封面沿用按曲目编号分配的壳色。
    private static func pick(_ art: CGImage) -> Int? {
        guard let c = canvas(24,24) else { return nil }
        c.draw(art,in:CGRect(x:0,y:0,width:24,height:24))
        straighten(c)
        let pixels = c.data!.assumingMemoryBound(to: UInt8.self)
        var bins = Array(repeating: SIMD4<Int32>.zero, count: 512), order = [Int]()
        for y in 0..<24 {
            for x in 0..<24 {
                let p = pixels + y*c.bytesPerRow + 4*x
                if p[3] < 128 { continue }
                let i = Int(p[0] >> 5)*64 + Int(p[1] >> 5)*8 + Int(p[2] >> 5)
                if bins[i].w == 0 { order.append(i) }
                bins[i] &+= .init(Int32(p[0]),Int32(p[1]),Int32(p[2]),1)
            }
        }
        var best: Vec?, score: Float = 0
        for i in order {
            let b = bins[i], n = Float(b.w)
            let rgb = Vec(Float(b.x),Float(b.y),Float(b.z))/n
            let chroma = rgb.max()-rgb.min(), rank = sqrt(n)*chroma
            if chroma > 35 && rank > score { score = rank; best = rgb/255 }
        }
        guard let rgb = best else { return nil }
        // 保留色相，调整 HSL 的饱和度与明度后取整到 sRGB。
        let mid = (rgb.max()+rgb.min())/2, span = rgb.max()-rgb.min()
        let light = min(0.65,max(0.47,mid)), sat = max(0.78,span/(1-abs(2*mid-1)))
        let adjusted = light + (rgb-mid)*(sat*(1-abs(2*light-1))/span)
        func byte(_ x: Float) -> Int { min(255,max(0,Int((255*x).rounded()))) }
        return byte(adjusted.x)<<16 | byte(adjusted.y)<<8 | byte(adjusted.z)
    }

    private struct Paper {
        let album: Bool, art: CGImage?, name, note: String

        static func clean(_ text: String) -> String {
            text.prefix(256).split(whereSeparator: \.isWhitespace).joined(separator:" ")
        }

        func sheet(_ device: MTLDevice, width w: Int, upright: Bool = false, edge: Bool = false) throws -> MTLTexture {
            let width: CGFloat = edge ? 1400 : 1340, height: CGFloat = edge ? 112 : 620
            let h = Int((CGFloat(w)*height/width).rounded())
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm_srgb,width:w,height:h,mipmapped:true)
            guard let map = device.makeTexture(descriptor:desc), let c = TapeLabel.canvas(w,h)
                else { throw Failure("无法生成磁带纸签") }
            c.translateBy(x:0,y:CGFloat(h))
            c.scaleBy(x:CGFloat(w)/width,y:-CGFloat(h)/height)
            c.interpolationQuality = .high
            c.setShouldSmoothFonts(true)
            c.setAllowsFontSubpixelPositioning(true)
            c.addPath(shape(edge))
            c.clip()
            c.setFillColor(red:252/255,green:252/255,blue:248/255,alpha:1)
            c.fill(CGRect(x:0,y:0,width:width,height:height))
            if edge { binding(c) } else { front(c,upright) }
            TapeLabel.upload(c,to:map)
            return map
        }

        private func shape(_ edge: Bool) -> CGPath {
            if edge {
                let x: CGFloat = album ? 5 : 95
                return CGPath(roundedRect:CGRect(x:x,y:2,width:1400-2*x,height:108),cornerWidth:14,cornerHeight:14,transform:nil)
            }
            if !album {
                return CGPath(roundedRect:CGRect(x:65,y:16,width:1210,height:222),cornerWidth:23,cornerHeight:23,transform:nil)
            }
            // 专辑纸签下缘绕过两个带轴。
            let path = CGMutablePath()
            path.move(to:CGPoint(x:44,y:8))
            path.addArc(tangent1End:CGPoint(x:1324,y:8),tangent2End:CGPoint(x:1324,y:36),radius:28)
            path.addArc(tangent1End:CGPoint(x:1324,y:380),tangent2End:CGPoint(x:1296,y:380),radius:28)
            for x: CGFloat in [994,346] {
                path.addLine(to:CGPoint(x:x+170,y:380))
                path.addCurve(to:CGPoint(x:x,y:292),control1:CGPoint(x:x+135,y:380),control2:CGPoint(x:x+116,y:292))
                path.addCurve(to:CGPoint(x:x-170,y:380),control1:CGPoint(x:x-116,y:292),control2:CGPoint(x:x-135,y:380))
            }
            path.addArc(tangent1End:CGPoint(x:16,y:380),tangent2End:CGPoint(x:16,y:352),radius:28)
            path.addArc(tangent1End:CGPoint(x:16,y:8),tangent2End:CGPoint(x:44,y:8),radius:28)
            path.closeSubpath()
            return path
        }

        private func cover(_ c: CGContext, _ frame: CGRect, _ upright: Bool = false) {
            guard let art else { return }
            let w = CGFloat(art.width), h = CGFloat(art.height), k = max(frame.width/w,frame.height/h)
            c.saveGState()
            c.addPath(CGPath(roundedRect:frame,cornerWidth:7,cornerHeight:7,transform:nil))
            c.clip()
            c.translateBy(x:frame.midX,y:frame.midY)
            if upright { c.rotate(by:-.pi/2) }
            c.scaleBy(x:k,y:-k)
            c.draw(art,in:CGRect(x:-w/2,y:-h/2,width:w,height:h))
            c.restoreGState()
        }

        private func front(_ c: CGContext, _ upright: Bool) {
            cover(c,album ? CGRect(x:40,y:30,width:246,height:246) : CGRect(x:1074,y:38,width:178,height:178),upright)
            c.translateBy(x:0.5/c.ctm.a,y:0.5/c.ctm.d)
            let x: CGFloat = album ? (art == nil ? 67 : 333) : 116, mid: CGFloat = album ? 152 : 127
            let width: CGFloat = (album ? 1270 : art == nil ? 1224 : 1032)-x
            if upright {
                var chars = Array(name.prefix(20)), cursor = x
                func step(_ ch: Character) -> CGFloat { ch == " " ? 0.45 : 1 }
                let count = chars.reduce(0) { $0+step($1) }
                let size = min(155,max(94,width/max(count,1)))
                if count*size > width+0.01 {
                    chars = Array(chars.prefix(Int(width/size)-1)) + ["⋮"]
                }
                for ch in chars {
                    let line = Line(String(ch),size,false)
                    line.draw(c,cursor+size/2,mid,vertical:true)
                    cursor += size*step(ch)
                }
                return
            }
            let title = Line.fit(name,width,album ? 106 : 95,63)
            title.draw(c,x,mid-(note.isEmpty ? 0 : 37)+3)
            if !note.isEmpty { Line.fit(note,width-2,66,40,true).draw(c,x+2,mid+58) }
        }

        private func binding(_ c: CGContext) {
            let edge: CGFloat = album ? 5 : 95, x = edge + (album && art != nil ? 157 : 38)
            cover(c,album ? CGRect(x:0,y:0,width:138,height:112) : CGRect(x:1400-edge-103,y:12,width:88,height:88))
            c.translateBy(x:0.5/c.ctm.a,y:0.5/c.ctm.d)
            let width = 1400-edge-x-(!album && art != nil ? 133 : 36)
            let title = Line.fit(name,width-(note.isEmpty ? 0 : 170),61,43)
            title.draw(c,x,60)
            let space = title.width+37
            if !note.isEmpty { Line.fit(note,width-space,41,34,true).draw(c,x+space,59) }
        }
    }

    struct Line {
        let line: CTLine, width, baseline, size: CGFloat
        init(_ text: String, _ size: CGFloat, _ sub: Bool, color: CGColor? = nil) {
            let latin = sub ? "HelveticaNeue-Medium" : "HelveticaNeue-Bold"
            let cjk = sub ? "PingFangSC-Medium" : "PingFangSC-Semibold"
            let fallback = CTFontDescriptorCreateWithNameAndSize(cjk as CFString,size)
            let style = CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute:latin,kCTFontCascadeListAttribute:[fallback]] as CFDictionary)
            let font = CTFontCreateWithFontDescriptor(style,size,nil)
            let ink = color ?? (sub ? CGColor(srgbRed:74/255,green:83/255,blue:91/255,alpha:1) :
                                       CGColor(srgbRed:25/255,green:36/255,blue:49/255,alpha:1))
            let attrs = [kCTFontAttributeName:font,kCTForegroundColorAttributeName:ink] as CFDictionary
            line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil,text as CFString,attrs))
            width = CTLineGetTypographicBounds(line,nil,nil,nil)
            baseline = size * 0.315
            self.size = size
        }
        // 先缩字号，仍放不下时按完整字符截断，保留组合表情。
        static func fit(_ text: String, _ width: CGFloat, _ size: CGFloat, _ minimum: CGFloat, _ sub: Bool = false) -> Line {
            let original = Line(text,size,sub)
            if original.width <= width { return original }
            let adjusted = max(minimum,floor(size*width/original.width))
            let scaled = Line(text,adjusted,sub)
            if scaled.width <= width { return scaled }
            var lo = 0, hi = text.count
            while hi-lo > 1 {
                let mid = (lo+hi)/2
                let test = Line(text.prefix(mid)+"…",adjusted,sub)
                if test.width <= width { lo = mid } else { hi = mid }
            }
            return Line(text.prefix(lo).trimmingCharacters(in:.whitespaces)+"…",adjusted,sub)
        }
        func draw(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, vertical: Bool = false) {
            c.saveGState()
            c.translateBy(x:x,y:y)
            if vertical { c.rotate(by:-.pi/2) }
            c.scaleBy(x:1,y:-1)
            c.textMatrix = .identity
            c.textPosition = CGPoint(x:vertical ? -width/2 : 0,y:-baseline-(vertical ? size*0.04 : 0))
            CTLineDraw(line,c)
            c.restoreGState()
        }
    }

    // 纸签材质按透明度裁边，颜色与透明度分开传。
    private static func straighten(_ canvas: CGContext) {
        var src = vImage_Buffer(data:canvas.data,height:vImagePixelCount(canvas.height),width:vImagePixelCount(canvas.width),rowBytes:canvas.bytesPerRow)
        var dest = src
        vImageUnpremultiplyData_RGBA8888(&src,&dest,vImage_Flags(kvImageNoFlags))
    }
    private static let linear: [Float] = (0...255).map {
        let x = Float($0)/255
        return 65535 * (x <= 0.04045 ? x/12.92 : pow((x+0.055)/1.055,2.4))
    }
    private static let srgb: [UInt8] = (0...65535).map {
        let x = Float($0)/65535
        return UInt8((255 * (x <= 0.0031308 ? x*12.92 : 1.055*pow(x,1/2.4)-0.055)).rounded())
    }
    // 车屏和纸签共用。在线性光下缩小，复用刚上传的画布空间。
    static func upload(_ canvas: CGContext, to map: MTLTexture, opaque: Bool = false) {
        if !opaque { straighten(canvas) }
        let pitch = canvas.bytesPerRow, pixels = canvas.data!.assumingMemoryBound(to:UInt8.self)
        let rgba = canvas.data!
        let linear = Self.linear, srgb = Self.srgb
        var w = canvas.width, h = canvas.height
        for level in 0..<map.mipmapLevelCount {
            map.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:level,withBytes:pixels,bytesPerRow:pitch)
            if w == 1 && h == 1 { break }
            let cols = max(1,w/2), rows = max(1,h/2), dx = Float(w)/Float(cols), dy = Float(h)/Float(rows)
            let right = w > 1 ? 4 : 0, down = h > 1 ? pitch : 0
            for y in 0..<rows {
                let v = (Float(y)+0.5)*dy-0.5, fy = v-Float(Int(v))
                for x in 0..<cols {
                    let u = (Float(x)+0.5)*dx-0.5, fx = u-Float(Int(u))
                    let src = Int(v)*pitch+4*Int(u), dest = y*pitch+4*x
                    // 大片空白与纯色无需做色彩变换。
                    if !opaque {
                        let word = rgba.load(fromByteOffset:src,as:UInt32.self)
                        if word == rgba.load(fromByteOffset:src+right,as:UInt32.self),
                           word == rgba.load(fromByteOffset:src+down,as:UInt32.self),
                           word == rgba.load(fromByteOffset:src+down+right,as:UInt32.self) {
                            rgba.storeBytes(of:word,toByteOffset:dest,as:UInt32.self)
                            continue
                        }
                    }
                    for c in 0..<3 {
                        let i = src+c, j = i+down
                        let a = linear[Int(pixels[i])]*(1-fx) + linear[Int(pixels[i+right])]*fx
                        let b = linear[Int(pixels[j])]*(1-fx) + linear[Int(pixels[j+right])]*fx
                        pixels[dest+c] = srgb[Int(a*(1-fy) + b*fy + 0.5)]
                    }
                    if opaque { pixels[dest+3] = 255 }
                    else {
                        let i = src+3, j = i+down
                        let a = Float(pixels[i])*(1-fx) + Float(pixels[i+right])*fx
                        let b = Float(pixels[j])*(1-fx) + Float(pixels[j+right])*fx
                        pixels[dest+3] = UInt8(a*(1-fy) + b*fy + 0.5)
                    }
                }
            }
            w = cols
            h = rows
        }
    }
}
