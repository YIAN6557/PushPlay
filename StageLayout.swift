// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit
import simd

// 屏幕坐标用点，Metal 坐标用像素。位置记作可用区内的比例，左下为零。
struct StageLayout {
    // 出场、选带和听歌的统一长宽比例。只改这里，范围 1/3 到 1。
    static let size: CGFloat = 1.0/3
    let area: NSRect, ppu, scale: CGFloat
    let browseX, parkX, hoverZoom: Float
    private let browseY, parkY, left, right, top: CGFloat
    let lens: StageLens
    var half: Float { Float(area.width/(2*ppu)) }

    init(_ area: NSRect, _ scale: CGFloat, ground: CGFloat? = nil, position: CGPoint? = nil,
         size: CGFloat = StageLayout.size) {
        self.area = area
        self.scale = min(2,scale)
        let floor = min(ground ?? 26,area.height/3)
        let vertical = min((area.height-floor)/5.32,ground == nil ? area.height/5.92 : .infinity)
        let unit = max(1,min(max(84,min(180,area.height*0.128)),area.width/13.7,vertical))*size
        ppu = unit
        let edge = area.width/(2*unit)
        // 默认停靠和拖到最右用同一条边界，第一次竖着拖也不横跳。
        let corner = edge-ActFlow.parkInset
        // 预留最外两盘抬起后的投影，悬停时整排不挪动。
        let margin = min(0.12,4/unit)
        let zoom = max(1.054,min(2.1,110/unit,(edge-5.715)/1.07))
        hoverZoom = Float(zoom)
        left = min(edge,5.715+1.07*zoom+margin)
        right = 5.56+1.07*zoom
        top = max(5.32,4.51+0.68*zoom)
        if let position {
            let x = (position.x-0.5)*area.width/unit, y = position.y*area.height
            browseX = Float(max(left-edge,min(edge-right,x)))
            parkX = Float(max(3.42-edge,min(corner,x)))
            browseY = max(0.6*unit,min(area.height-top*unit,y))
            parkY = max(0.6*CGFloat(ActFlow.parkScale)*unit,min(area.height-3.18*unit,y))
        } else {
            browseX = 0
            parkX = Float(corner)
            browseY = ground == nil ? max(floor,0.6*unit) : floor
            parkY = ground == nil ? max(floor,0.6*unit*CGFloat(ActFlow.parkScale)) : floor
        }
        lens = StageLens(browse:browseX,park:parkX,corner:Float(edge*size-ActFlow.parkInset),size:Float(size))
    }

    func place(_ actor: Motion) {
        actor.place(half:half,browse:browseX,park:parkX)
    }
    func root(_ stage: Stage) -> Matrix { stage.motion.car.root }
    func origin(_ root: Matrix) -> CGPoint {
        let k = CGFloat((1-root.columns.0.x)/(1-ActFlow.parkScale))
        return CGPoint(x:area.midX+CGFloat(root.columns.3.x)*ppu,y:area.minY+browseY+(parkY-browseY)*k)
    }

    // 同一段行程只平移画布，不在每一帧重建。给绕车的脚尖和地影留出下沿。
    func frame(_ stage: Stage) -> NSRect {
        let m = root(stage), at = origin(m)
        var l = left, r = right, h = top, bottom: CGFloat = 0.6
        switch stage.step {
        case .sit:
            // 从冒星到坐回去始终用同一块画布，胯低过坐垫时不切换窗口。
            if stage.motion.dizzyTime != nil {
                let k = CGFloat(ActFlow.parkScale)
                l = 4.25*k; r = 4.45*k; h = 5.55*k; bottom = 0.79*k
                break
            }
            let standing = (stage.motion.joints["hip"]?.columns.3.y ?? 0) < 1.75
            l = (standing ? 6 : 3.32)*CGFloat(ActFlow.parkScale)
            r = 4.45*CGFloat(ActFlow.parkScale)
            h = (standing ? 3.6 : 5.12)*CGFloat(ActFlow.parkScale)
            bottom *= CGFloat(ActFlow.parkScale)
        case .enter, .leave, .park, .reopen:
            l = 6; r = 4.45; h = 3.85
        default: break
        }
        if let box = stage.fireworkBox {
            // 从下车到坐回去用同一块画布，盖住鞭炮和烟花能到的地方。
            let s = CGFloat(m.columns.0.x)
            if stage.step == .sit { l = 4.25*s; r = 4.45*s; h = 5.55*s }
            l = max(l,box.left*s); r = max(r,box.right*s); h = max(h,box.height*s); bottom = max(bottom,0.79*s)
        }
        let extra: CGFloat = stage.note == nil ? 0 : 80
        let width = min(area.width,max(extra > 0 ? 360 : 0,ceil((l+r)*ppu)+2))
        let height = min(area.height,ceil((h+bottom)*ppu)+2+extra)
        let x = at.x+(r-l)*ppu/2-width/2
        let below = extra > 0 && area.maxY-at.y < h*ppu+extra
        let y = at.y-bottom*ppu-1-(below ? extra : 0)
        return NSRect(x:max(area.minX,min(area.maxX-width,round(x))),
                      y:max(area.minY,min(area.maxY-height,round(y))),width:width,height:height)
    }
    // 提示贴着看得见的东西放。磁带摊开时在磁带上方，收好后跟到帽顶。
    func bubble(_ stage: Stage, in rect: NSRect, size: NSSize) -> NSRect {
        let m = root(stage), at = origin(m), unit = ppu*CGFloat(m.columns.0.x), gap: CGFloat = 8
        let ground = at.y-rect.minY
        var x = rect.width/2, peak = ground+top*unit+4
        let dizzy = stage.motion.dizzyTime != nil
        switch stage.step {
        case .open, .browse, .exchange, .fold, .deal, .swap, .insert, .eject, .pack: break
        case .sit where dizzy:
            // 随头下降，最低让开车顶和新春挂件。用轨道上缘，避免每颗星经过都抖一次。
            let eye = lens.eye(m)
            let p = actPoint(stage.motion.joints["head"] ?? identity,Vec(0,0.54,0))
            let q = p + (p-eye)*(p.z/(eye.z-p.z))
            var reach: Float = 0.78
            if let stars = StageStars(stage.motion) {
                let burst = actPeak(stars.time,2.8,2.9,3.03,3.12)
                reach += (1.08+0.44*burst)*actPeak(stars.time,0,0.11,3.03,3.12)*stars.release
                for i in 0..<StageStars.count {
                    guard let m = stars.pose(i) else { continue }
                    let a = m.columns.3, r = simd_length(m.columns.0)
                    reach = max(reach,(a.y+r-eye.y*a.z/eye.z)/(1-a.z/eye.z)-q.y)
                }
            }
            x = at.x-rect.minX+CGFloat(q.x)*unit
            peak = ground+CGFloat(max(stage.festival ? 3.12 : 2.22,q.y+reach))*unit+gap
        default:
            let seated = stage.step == .sit && (stage.motion.joints["hip"]?.columns.3.y ?? 0) >= 1.75
            if !seated { x = at.x-rect.minX-0.45*unit }
            let sight = stage.motion.profile.sightHeight
            peak = ground+(CGFloat(seated ? sight.y : sight.x)+0.95)*unit+gap
        }
        let below = ground > 0.6*ppu+4
        let y = below ? ground-(dizzy ? 0.76 : 0.45)*unit-gap-size.height : peak
        return NSRect(x:floor(max(6,min(rect.width-size.width-6,x-size.width/2))),
                      y:floor(max(4,min(rect.height-size.height-4,y))),width:size.width,height:size.height)
    }
    func view(_ rect: NSRect, root: Matrix, offline: Bool = false) -> View {
        let at = origin(root), unit = ppu*CGFloat(root.columns.0.x)
        let cx = (rect.midX-at.x)/unit, cy = (rect.midY-at.y)/unit
        // 大显示器只限离屏采样总量，桌面上的大小和点击坐标保持原样。
        let budget: CGFloat = root.columns.0.x < 0.6 && rect.width <= 5.5*ppu ? 1_280_000 : 3_800_000
        let ratio = offline ? scale : min(scale,sqrt(budget/(rect.width*rect.height)))
        let w = max(1,Int((rect.width*ratio).rounded())), h = max(1,Int((rect.height*ratio).rounded()))
        return View(w,h,unit:Float(unit*ratio),x:Float(cx),y:Float(cy),eye:lens.eye(root),close:offline)
    }
}

extension View {
    // 用身体根节点定平面，点头、晃肩都不会把静止的鼠标推到范围外。
    func cursor(_ pixel: SIMD2<Float>, motion: Motion) -> SIMD2<Float>? {
        let profile = motion.profile
        guard let root = motion.joints[profile.root]?.columns.3, let hip = motion.joints["hip"]?.columns.3 else { return nil }
        let p = plane(pixel,z:root.z)
        let height = hip.y > 1.75 ? profile.sightHeight.y : profile.sightHeight.x
        let dx = p.x-root.x, dy = p.y-root.y-height
        let car = motion.settled && abs(p.x) <= 3.25 && p.y >= -0.45 && p.y <= 2.25
        return dx*dx+dy*dy <= 6.76 || car ? SIMD2(p.x,p.y) : nil
    }

    func plane(_ pixel: SIMD2<Float>, z: Float) -> Vec {
        let q = SIMD2(pixel.x-Float(width)/2,Float(height)/2-pixel.y)/camera.w
        let p = Vec(q.x+center.x,q.y+center.y,0)
        return p+(Vec(camera.x,camera.y,camera.z)-p)*(z/camera.z)
    }
    func project(_ p: Four) -> SIMD2<Float> {
        let d = p.z/camera.z
        let x = (p.x-camera.x*d)/(1-d)-center.x, y = (p.y-camera.y*d)/(1-d)-center.y
        return SIMD2(Float(width)/2+x*camera.w,Float(height)/2-y*camera.w)
    }
}

enum StageHit: Equatable { case tape(Int), button(Int), actor, car, notice }

extension Stage {
    func pick(_ pixel: SIMD2<Float>, in view: View, rest: Bool = false) -> StageHit? {
        guard let motion else { return nil }
        let p = view.plane(pixel,z:0)
        let ray = Vec(view.camera.x,view.camera.y,view.camera.z)-p
        let body = motion.body
        func inside(_ m: Matrix, _ r: Vec) -> Bool {
            let inv = m.inverse, a = inv*Four(p,1), b = inv*Four(ray,0)
            let v = Vec(a.x,a.y,a.z), d = Vec(b.x,b.y,b.z)
            let lo = (-r-v)/d, hi = (r-v)/d
            return simd_min(lo,hi).max() <= simd_max(lo,hi).min()
        }
        if choosing {
            // 放大后会盖到邻盘，鼠标横向划过时仍先按原来六个槽位选。
            let slots = step == .browse ? StageTape.open : positions
            for i in 0..<6 where available(i) {
                let box = rest && i == hover ? Vec(0.8,0.53,0.08) : Vec(0.775,0.49,0.08)
                if inside(body*slots[i],box) { return .tape(i) }
            }
            if let i = hover, inside(body*positions[i],Vec(0.7554,0.483,0.08)) { return .tape(i) }
        }
        // 摔到车前以后，挡在按钮前的爪子和鞋也归浣熊。透明处仍先由像素掩码排除。
        if motion.dizzyTime != nil {
            func front(_ joint: String, _ shift: Vec, _ volume: Vec) -> Bool {
                guard let m = motion.joints[joint], m.columns.3.z > 0.827 else { return false }
                return inside(m*actMatrix(shift),volume)
            }
            if front("head",Vec(0,0.49,0),Vec(0.65,0.61,0.76)) ||
                front("torso",Vec(0,0.32,0),Vec(0.38,0.49,0.52)) { return .actor }
            for side in ActRig.sides {
                if front("foot_"+side,Vec(0.09,0,0),Vec(0.29,0.16,0.17)) ||
                    front("hand_"+side,.zero,Vec(repeating:0.18)) ||
                    front("thigh_"+side,Vec(0,-0.21,0),Vec(0.18,0.23,0.18)) ||
                    front("shin_"+side,Vec(0,-0.21,0),Vec(0.18,0.23,0.18)) { return .actor }
            }
        }
        // 扩大三键整组的外沿，组内从相邻键的中点分开。
        let key = body.inverse*Four(view.plane(pixel,z:0.827),1)
        let dx = key.x+0.974, pad = min(0.13,2.5/view.camera.w)
        if abs(dx) <= 0.282+pad && abs(key.y-0.433) <= 0.12+pad {
            return .button(dx < -0.09 ? 0 : dx > 0.09 ? 2 : 1)
        }
        if let head = motion.joints["head"], inside(head * .move(0,0.45,0),Vec(0.86,0.8,0.87)) { return .actor }
        if let hip = motion.joints["hip"], inside(hip,Vec(0.77,1.11,0.68)) { return .actor }
        if p.x < -2.77 || p.y > 2.15 && abs(p.x) < 1.6 && motion.car.lid < 0.1 { return .actor }
        if p.x > -2.95 && p.x < 3.45 && p.y < 3.36 { return .car }
        return nil
    }
}
