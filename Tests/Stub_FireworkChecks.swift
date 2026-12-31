// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit
import simd

// 放烟花的联测。只跑舞台和动作，不建窗口，不画火花。
@MainActor private final class FireworkRun {
    let stage: Stage, layout: StageLayout
    private(set) var clock = 0.0
    // 逐格的最大位移，换算成每秒走多少。
    private(set) var speed = [String:Float](), worst = [String:Double]()
    private var last = [String:Vec](), lastBarrel: Matrix?
    private(set) var starts = 0, running = false
    // 开演到坐稳（站着版是回到车把）用了多久。
    private(set) var began: Double?, ended: Double?
    var length: Float { Float((ended ?? .infinity)-(began ?? 0)) }
    private(set) var frames = Set<String>(), barrelJump: Float = 0

    static let screen = NSRect(x:0,y:58,width:1512,height:891)
    static let parts = ["hip","head","hand_L","hand_R","foot_L","foot_R"]

    private let seed: UInt64
    init(_ place: StageLayout? = nil, browse: Bool = false, seed: UInt64 = 4387) {
        self.seed = seed
        let layout = place ?? StageLayout(Self.screen,2)
        self.layout = layout
        stage = Stage(root:URL(fileURLWithPath:"."),musicPID:{ nil })
        stage.fireworkSeed = 2027
        stage.onEvent = { [weak stage] event in
            if case .play = event { stage?.nowPlaying(NowPlaying(playing:true,title:"夜间列车",artist:"")) }
        }
        stage.setLibrary((0..<6).map { TapeItem(id:"m\($0)",kind:.playlist,name:"测试 \($0)",artist:"") })
        enter(browse)
    }
    func enter(_ browse: Bool) {
        stage.begin(Motion(seed:seed),half:layout.half,layout:layout)
        last = [:]
        for _ in 0..<600 where !(browse ? stage.motion.standing : stage.step == .sit && stage.motion.seated) {
            if stage.step == .browse && !browse { stage.select(3) }
            stage.advance(1/20)
        }
        precondition(browse ? stage.motion.standing : stage.motion.seated,"没有就位")
        for _ in 0..<30 { stage.advance(1/20) }
    }

    var motion: Motion! { stage.motion }
    var time: Float? { stage.motion?.fireworkTime }
    var plan: ActFirework.Plan { stage.motion.fireworkPlan }

    // 走一格，顺带量连续性。
    func step(_ dt: Double) {
        stage.advance(dt)
        clock += dt
        guard let motion = stage.motion else { last = [:]; lastBarrel = nil; return }
        let now = motion.fireworkTime != nil
        if now && !running { starts += 1; began = clock; ended = nil }
        running = now
        if ended == nil, !now, began != nil, motion.seated || motion.standing { ended = clock }
        for name in Self.parts {
            guard let p = motion.joints[name].map({ actPoint($0) }) else { continue }
            if let old = last[name] {
                let v = simd_distance(p,old)/Float(dt)
                if v > speed[name,default:0] { speed[name] = v; worst[name] = clock }
            }
            last[name] = p
        }
        let barrel = stage.fireworkSample?.barrel
        if let barrel, let lastBarrel {
            barrelJump = max(barrelJump,simd_distance(actPoint(barrel),actPoint(lastBarrel))/Float(dt))
        }
        lastBarrel = barrel
        if stage.show != nil { frames.insert("\(layout.frame(stage))") }
    }
    func run(_ seconds: Double, fps: Int = 60, until done: (() -> Bool)? = nil) {
        let dt = 1/Double(fps)
        for _ in 0..<Int((seconds*Double(fps)).rounded()) {
            if done?() == true { return }
            step(dt)
        }
    }
    func start(fps: Int = 60) {
        stage.setFestival(true,switched:true)
        run(1.2,fps:fps) { self.time != nil }
        precondition(time != nil,"切到新春版后没有开演")
    }
    // 跑到开演后的第几秒。
    func reach(_ t: Float, fps: Int = 60) {
        run(30,fps:fps) { (self.time ?? .infinity) >= t }
    }
    func resetSpeed() { speed = [:]; barrelJump = 0 }
    func calm(_ label: String, _ rate: Float = 1) {
        // 跑步时手脚最快。瞬移会比这些数大一个量级。
        for (name,limit) in [("hip",20.0),("head",22.0),("hand_L",32.0),("hand_R",32.0),("foot_L",34.0),("foot_R",34.0)] {
            let v = speed[name,default:0]
            precondition(v < Float(limit)*rate,"\(label) \(name) 一格跳了每秒 \(v)，在 \(worst[name] ?? 0) 秒")
        }
        precondition(barrelJump < 14*rate,"\(label) 鞭炮一格跳了每秒 \(barrelJump)")
    }
}

@MainActor extension IntegratedChecks {
    static func checkFirework() {
        fireworkRules()
        fireworkFlow()
        fireworkPoses()
        fireworkInterrupts()
        fireworkCorners()
        fireworkWithDizzy()
        print("放烟花：触发规则、完整流程、十种坐姿起跳、逐步打断、四角、与晃晕互斥")
    }

    // 歪坐、抱尾巴、靠着时切过去，起跳都不能闪。
    private static func fireworkPoses() {
        for i in 0..<10 {
            let r = FireworkRun(seed:UInt64(i)*7919+7)
            r.run(1.7*Double(i),fps:20)
            r.resetSpeed()
            r.start()
            r.reach(1)
            r.calm("第 \(i) 种坐姿")
        }
    }

    // 什么时候演，演几次。
    private static func fireworkRules() {
        // 启动时本来就是新春版，不算切换。
        var r = FireworkRun()
        r.stage.setFestival(true)
        r.run(6,fps:30)
        precondition(r.starts == 0 && r.stage.show == nil && r.stage.fireworkDue == nil,"没切换也演了")
        // 已经是新春版，再报一次同样的状态也不演。
        r.stage.setFestival(true,switched:true)
        r.run(3,fps:30)
        precondition(r.starts == 0,"没有变化也演了")
        // 换回日常再切过去，算一次新的切换。
        r.stage.setFestival(false,switched:true)
        r.run(1,fps:30)
        r.start(fps:30)
        precondition(r.plan.seat && r.stage.fps == 60,"表演时应是 60 格")
        r.run(20,fps:30) { r.time == nil && r.stage.show == nil }
        r.run(8,fps:30)
        precondition(r.starts == 1 && r.motion.seated && r.stage.fireworkBox == nil && r.stage.fps == 30,"演完应回到平时")

        // 藏着时切换：记住，下次叫出来坐下后演一次。站着选带时不演。
        r = FireworkRun()
        r.stage.dismiss()
        r.run(8,fps:30) { r.stage.mode == .hidden }
        precondition(r.stage.mode == .hidden)
        r.stage.setFestival(true,switched:true)
        precondition(r.stage.fireworkDue == .seat)
        r.stage.begin(Motion(seed:9),half:r.layout.half,layout:r.layout)
        r.run(12,fps:30) { r.stage.step == .browse && r.motion.standing }
        r.run(3,fps:30)
        precondition(r.starts == 0 && r.stage.step == .browse,"藏着时切换的，不该在选带时演")
        r.stage.select(2)
        r.run(20,fps:30) { r.time != nil }
        precondition(r.starts == 1 && r.stage.step == .sit && r.plan.seat,"叫出来坐下后没有演")
        r.run(20,fps:30) { r.time == nil && r.stage.show == nil }
        r.run(6,fps:30)
        precondition(r.starts == 1 && r.motion.seated)

        // 站在车边选带：手上空了才演。鼠标停在磁带上先等。
        r = FireworkRun(browse:true)
        r.stage.point(1)
        r.stage.setFestival(true,switched:true)
        r.run(2,fps:30)
        precondition(r.starts == 0,"鼠标停在磁带上时不该开演")
        r.stage.point(nil)
        r.run(1.5,fps:30) { r.time != nil }
        precondition(r.starts == 1 && !r.plan.seat && r.stage.step == .browse,"选带空下来后没有从站着开演")
        // 用户点了磁带就让位。
        r.reach(5)
        r.resetSpeed()
        r.stage.select(2)
        let picked = r.clock
        r.run(0.3)
        precondition(r.stage.fireworkSample == nil,"点磁带后 0.3 秒火花没收干净")
        r.run(3) { r.stage.step != .browse }
        precondition(r.stage.step == .insert && r.clock-picked < 1.2 && r.time == nil,"点了磁带没有及时让位")
        r.run(20,fps:30) { r.stage.step == .sit && r.motion.seated }
        r.run(6,fps:30)
        // 让位时舞台按两倍速走。
        r.calm("选带让位",2)
        precondition(r.starts == 1 && r.motion.seated && r.stage.show == nil && r.stage.fireworkBox == nil)

        // 站着版完整演完，回到车把后接着选带。
        r = FireworkRun(browse:true)
        r.start()
        r.run(20) { r.time == nil && r.stage.show == nil }
        r.run(2)
        r.calm("站着版")
        precondition(r.starts == 1 && r.motion.standing && r.stage.step == .browse && r.frames.count == 1)

        // 从车把出发只往左边去。左边放不下就等坐好，再照坐着的演。
        var waited = 0
        for x in [0.0,0.5,1.0] {
            r = FireworkRun(StageLayout(FireworkRun.screen,2,position:CGPoint(x:x,y:0.5)),browse:true)
            r.stage.setFestival(true,switched:true)
            r.run(2.5,fps:30) { r.time != nil }
            if r.time != nil {
                precondition(!r.plan.seat && r.plan.side < 0,"站着版不该绕到车右边")
                continue
            }
            waited += 1
            r.stage.select(2)
            r.run(20,fps:30) { r.time != nil }
            precondition(r.starts == 1 && r.plan.seat && r.plan.side > 0,"左边放不下时没有等到坐好再演")
        }
        precondition(waited > 0 && waited < 3,"站着版左右两种情形没有都测到 \(waited)")
    }

    // 从头到尾：时间、道具不飘、连续、窗口只变两次。
    private static func fireworkFlow() {
        for fps in [20,30,60] {
            let r = FireworkRun()
            r.stage.setLowPower(fps == 20)
            let before = r.layout.frame(r.stage)
            r.start(fps:fps)
            let p = r.plan, show = r.stage.show!
            precondition(abs(show.fuseDuration-p.fuse) < 0.001 && p.cover+0.26 < p.pop,"捂好耳朵才能响")
            precondition(r.stage.fps == (fps == 20 ? 30 : 60))
            let dt = 1/Double(fps)
            var held = 0, planted = 0, touched: Float = 9, lit: Float = 9, low: Float = 9
            var grab: (min: Float, max: Float) = (9,0)
            while r.time != nil || r.stage.show != nil {
                r.step(dt)
                precondition(r.clock < 40,"没有演完")
                guard let t = r.time, let sample = r.stage.fireworkSample else { continue }
                if let barrel = sample.barrel {
                    let base = actPoint(barrel)
                    low = min(low,base.y)
                    if t < p.arrive+FireworkPose.set {
                        // 筒从手腕算出来，离手的距离只随大小变。
                        let hand = actPoint(r.motion.joints["hand_"+ActRig.sides[p.near]]!)
                        let d = simd_distance(base+Quat(barrel).act(Vec(0,0.4,0))*simd_length(simd_make_float3(barrel.columns.1)),hand)
                        grab = (min(grab.min,d),max(grab.max,d))
                        held += 1
                    } else {
                        precondition(barrel == show.planted,"落地后鞭炮应停在约定的地面点")
                        planted += 1
                    }
                }
                if let stick = sample.incense, let tip = sample.tip {
                    let d = simd_distance(actPoint(stick,Vec(0,0.66,0)),tip)
                    if abs(t-p.tap) < 0.09 { touched = min(touched,d) }
                    if abs(t-p.lit) < 0.09 { lit = min(lit,d) }
                }
            }
            r.run(1.5,fps:fps)
            if fps == 60 { r.calm("完整流程") }
            precondition(held > fps/2 && planted > 5*fps,"鞭炮没有先拿在手里再放到地上")
            precondition(grab.max < 0.33 && low > -0.012,"鞭炮离手 \(grab) 或沉到地下 \(low)")
            precondition(touched < 0.1 && lit < 0.1,"香头没有碰到引线 \(touched) \(lit)")
            precondition(r.starts == 1 && r.motion.seated && (12...15).contains(r.length),"用了 \(r.length) 秒")
            precondition(r.frames.count == 1 && r.layout.frame(r.stage) == before,"窗口应只放大一次、缩回一次")
            precondition(r.stage.fireworkBox == nil && r.stage.fps == (fps == 20 ? 20 : 30))
        }
    }

    // 每一步都能打断。火花 0.3 秒内收干净，浣熊顺着走回去。
    private static func fireworkInterrupts() {
        let moments: [Float] = [0.1,0.33,0.5,0.75,1.2,1.9,2.4,2.8,3.3,3.72,4.0,4.5,5.0,5.5,6.2,6.42,6.6,6.9,7.3,7.8,9,11,12.3,12.75,13.1]
        let moved = StageLayout(FireworkRun.screen,2,position:CGPoint(x:0.4,y:0.3))
        var count = 0
        for (k,kind) in ["日常","叫出","藏起","放完","拖走","退出","暂停","切歌"].enumerated() {
            for (n,at) in moments.enumerated() where k == 0 || n%2 == k%2 {
                let r = FireworkRun()
                r.start()
                r.reach(at)
                guard r.time != nil else { continue }
                r.resetSpeed()
                var quit = false
                switch kind {
                case "日常": r.stage.setFestival(false,switched:true)
                case "叫出": r.stage.tap(.car)
                case "藏起": r.stage.dismiss()
                case "放完": r.stage.ended()
                case "拖走": r.stage.hold(true); r.stage.arrange(moved); r.stage.hold(false)
                case "退出": r.stage.quit { quit = true }
                case "暂停": r.stage.nowPlaying(NowPlaying(playing:false,title:"夜间列车",artist:""))
                default: r.stage.nowPlaying(NowPlaying(playing:true,title:"下一首",artist:""))
                }
                let label = "\(kind) \(at) 秒"
                if kind == "暂停" || kind == "切歌" {
                    // 音乐上的事不打断，演完照常坐回去。
                    r.run(20) { r.time == nil && r.stage.show == nil }
                    r.run(1.5)
                    precondition(r.motion.seated && r.starts == 1,label+" 没有演完")
                    r.calm(label)
                    count += 1
                    continue
                }
                r.run(0.3)
                precondition(r.stage.motion == nil || r.stage.fireworkSample == nil,label+" 火花 0.3 秒内没收干净")
                switch kind {
                case "日常","拖走":
                    r.run(6) { r.motion.seated && r.stage.show == nil }
                    precondition(r.motion.seated && r.stage.step == .sit && r.stage.fireworkBox == nil,label+" 没有坐回去")
                    r.run(3,fps:30)
                    precondition(r.starts == 1 && r.motion.seated,label+" 又演了一次")
                case "叫出","放完":
                    r.run(12) { r.stage.step == .browse && r.motion.standing }
                    precondition(r.stage.step == .browse && r.stage.show == nil && r.stage.fireworkBox == nil,label+" 没有回到选带")
                case "藏起":
                    r.run(8) { r.stage.mode == .hidden }
                    precondition(r.stage.mode == .hidden && r.stage.show == nil,label+" 没有藏起来")
                default:
                    r.run(3) { quit }
                    precondition(quit && r.stage.mode == .hidden,label+" 没有退出")
                }
                // 退出时舞台按十二倍速收场。
                r.calm(label,kind == "退出" ? 12 : 1)
                count += 1
            }
        }
        precondition(count > 90,"打断的情形太少 \(count)")
        print("放烟花打断：\(count) 种时刻和方式，火花都在 0.3 秒内收干净")
    }

    // 四个角和中间。鞭炮在空的一侧，浣熊、道具和烟花都在窗口里，窗口在屏幕里。
    private static func fireworkCorners() {
        let screens = [CGSize(width:1024,height:661),CGSize(width:1512,height:891),
                       CGSize(width:900,height:1300),CGSize(width:2560,height:1560)]
        let spots = [(0.0,0.0),(1,0),(0,1),(1,1),(0.5,0.5),(0.5,0),(0.5,1),(0.27,0.6),(0.73,0.4)]
        var rights = 0, small: Float = 1, short: Float = 99, long: Float = 0, low: Float = 99
        for (i,size) in screens.enumerated() {
            for (j,spot) in spots.enumerated() {
                let area = NSRect(origin:CGPoint(x:-size.width+19,y:-103),size:size)
                let layout = StageLayout(area,(i+j)%2 == 0 ? 1 : 2,position:CGPoint(x:spot.0,y:spot.1))
                let r = FireworkRun(layout)
                let label = "\(Int(size.width))×\(Int(size.height)) 位置 \(spot)"
                let at = layout.origin(r.motion.car.root), unit = layout.ppu*CGFloat(ActFlow.parkScale)
                let left = Float((at.x-area.minX)/unit), right = Float((area.maxX-at.x)/unit)
                r.start(fps:30)
                let p = r.plan, show = r.stage.show!
                // 两边都放得下时放在更空的一侧。
                precondition(p.side == (left-5.85 >= right-6.3 ? -1 : 1),label+" 鞭炮放错了边")
                precondition(show.scale > 0.6,label+" 鞭炮缩得太小 \(show.scale)")
                let rect = layout.frame(r.stage)
                precondition(area.insetBy(dx:-0.5,dy:-0.5).contains(rect),label+" 窗口出了屏幕")
                let view = layout.view(rect,root:r.motion.car.root)
                func inside(_ point: Vec, _ pad: Float, _ what: String) {
                    let q = view.project(Four(point,1))
                    let m = pad*view.camera.w
                    precondition(q.x-m >= -1 && q.x+m <= Float(view.width)+1 && q.y-m >= -1 && q.y+m <= Float(view.height)+1,
                                 label+" "+what+" 出了窗口 \(q) 窗口 \(view.width)×\(view.height)")
                }
                // 花冠、升空的路和筒都要在窗口里。
                let mouth = show.ground+Vec(0,0.82*show.scale,0)
                for shell in show.shells {
                    inside(shell.center,shell.radius,"花冠")
                    for k in 0...8 { inside(shell.path(mouth,Float(k)/8),0.05,"升空") }
                }
                inside(show.ground,0.3*show.scale,"鞭炮")
                while r.time != nil || r.stage.show != nil {
                    r.step(1.0/30)
                    precondition(r.clock < 40,label+" 没有演完")
                    guard r.time != nil else { continue }
                    for (name,pad) in [("head",0.95),("foot_L",0.2),("foot_R",0.2),("hand_L",0.12),("hand_R",0.12),("sway_tail_5",0.3)] {
                        if let m = r.motion.joints[name] { inside(actPoint(m),Float(pad),name) }
                    }
                    if let stick = r.stage.fireworkSample?.incense { inside(actPoint(stick,Vec(0,0.66,0)),0.05,"香") }
                }
                r.run(1,fps:30)
                precondition(r.frames.count == 1 && r.motion.seated && (12...15).contains(r.length),label+" 用了 \(r.length) 秒")
                if p.side > 0 { rights += 1 }
                small = min(small,show.scale); low = min(low,show.height)
                short = min(short,r.length); long = max(long,r.length)
            }
        }
        print(String(format:"放烟花四角：%d 种屏幕位置，%d 次放右边，筒最小比例 %.2f，烟花最矮 %.2f，全程 %.2f 到 %.2f 秒",
                     screens.count*spots.count,rights,small,low,short,long))
    }

    // 和晃晕不打架。
    private static func fireworkWithDizzy() {
        typealias Point = SIMD2<Float>
        // 正在摔时切到新春版，等坐回去再演。
        var r = FireworkRun()
        r.stage.startDizzy()
        precondition(r.motion.dizzyTime != nil)
        r.run(1.4)
        r.stage.setFestival(true,switched:true)
        var early = false
        r.run(12) {
            if r.motion.dizzyTime != nil && r.time != nil { early = true }
            return r.time != nil
        }
        precondition(!early && r.time != nil && r.motion.dizzyTime == nil && r.plan.seat,"摔的时候不该开演")
        // 放烟花时怎么晃鼠标都不累计晕度。
        r = FireworkRun()
        r.start()
        let center = Point(0.18,3.62)
        var stamp = r.stage.time
        while r.time != nil {
            for _ in 0..<2 {
                stamp += 1.0/120
                let a = Float(stamp*Double.pi)*6
                r.stage.look(center+Point(cos(a),0))
                r.stage.trackShake(center+Point(cos(a),0),at:stamp)
            }
            r.step(1.0/60)
            precondition(r.motion.shakeLevel == 0 && r.motion.dizzyTime == nil,"放烟花时累计了晕度")
            precondition(r.clock < 40)
        }
        // 直接叫它晕也不理。
        r = FireworkRun()
        r.start()
        r.reach(3)
        r.stage.startDizzy()
        precondition(r.motion.dizzyTime == nil)
    }
}
