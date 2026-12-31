// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit
import simd

// 合并后用实际动作和舞台跑时间线。只调 begin，不创建窗口和 Metal 设备。
@main @MainActor
struct IntegratedChecks {
    // 用实际镜头投影鼠标，再读合成完的头轴和眼球方向。各方向取同一帧。
    static func checkCursor(_ sit: Bool) throws {
        typealias Point = SIMD2<Float>
        let layout = StageLayout(NSRect(x:0,y:0,width:1440,height:900),2)
        let profile = ActorProfile.raccoon
        let center = sit ? Four(profile.seat.x,profile.sightHeight.y,profile.seat.z,1) : Four(ActRig.x,profile.sightHeight.x,0,1)
        let dt = sit ? 1.0/30 : 1.0/60
        func actor() -> Motion {
            let m = Motion(seed:4387)
            layout.place(m)
            m.cue(sit ? .park : .browse)
            for _ in 0..<360 {
                m.update(dt,PerformanceInput(lens:layout.lens,playing:sit))
                if m.settled { break }
            }
            precondition(m.settled && (m.joints["hip"]!.columns.3.y > 1.75) == sit)
            return m
        }
        let m = actor()
        let view = View(576,392,unit:40,x:center.x,y:center.y,eye:layout.lens.eye(m.car.root),close:false)
        func aim(_ point: Four) throws -> Point {
            guard let p = view.cursor(view.project(point),motion:m) else { throw Failure("漏看鼠标位置 \(point)") }
            return p
        }
        for point in [Four(-1.74,0.429,0.63,1),Four(1.668,0.429,0.63,1),Four(-0.974,0.433,0.827,1),
                      Four(0.13,1.03,0.69,1),Four(2.64,1,0.45,1),Four(center.x,0,0,1),
                      m.joints["foot_L"]!.columns.3,m.joints["foot_R"]!.columns.3] {
            _ = try aim(point)
        }
        precondition(view.cursor(view.project(center+Four(8,0,0,0)),motion:m) == nil)
        func angles(_ a: Motion) -> Four {
            let head = a.joints["head"]!.columns.0
            let eye = simd_normalize(a.eyes[0].sight+a.eyes[1].sight)
            return Four(-atan2(head.z,head.x),asin(head.y),-atan2(eye.z,eye.x),asin(eye.y))
        }
        func hold(_ a: Motion, _ p: Point?, _ seconds: Double) {
            let input = PerformanceInput(lens:layout.lens,pointer:p,playing:sit)
            for _ in 0..<Int((seconds/dt).rounded()) { a.update(dt,input) }
        }
        hold(m,try aim(center),0.8)
        let neutral = angles(m)
        var up: Float = 0, down: Float = 0
        for i in 0..<8 {
            let t = Float(i) * .pi/4, x = cos(t), y = sin(t)
            let a = actor()
            hold(a,try aim(center+Four(1.8*x,1.8*y,0,0)),0.8)
            let d = angles(a)-neutral
            if abs(x) > 0.5 { precondition(d.x*x > 0.12 && d.z*x > 0.028,"鼠标水平偏转有误 \(i) \(d)") }
            if abs(y) > 0.5 { precondition(d.y*y > 0.09 && d.w*y > 0.025,"鼠标俯仰有误 \(i) \(d)") }
            if i == 2 { up = d.y }
            if i == 6 {
                down = -d.y
                for j in 0...1 { precondition(a.eyes[j].aperture.y < m.eyes[j].aperture.y) }
            }
        }
        precondition(min(up,down) > 0.2 && abs(up-down) < 0.08)

        let start = try aim(center-Four(0,1.8,0,0))
        hold(m,start,0.65)
        let frames = Int(6/dt)
        var previous = angles(m), peak = Four.zero
        for frame in 1...frames {
            let t = Float(frame) * (4 * .pi/Float(frames))
            let point = try aim(center+Four(1.8*sin(t),-1.8*cos(t),0,0))
            hold(m,point,dt)
            let next = angles(m)
            peak = simd_max(peak,abs(next-previous))
            previous = next
        }
        precondition(peak.max() < Float(dt)*3.5,"绕圈有跳变 \(peak)")
        hold(m,start,0.5)
        let stopped = angles(m)
        hold(m,start,0.25)
        precondition(abs(angles(m)-stopped).max() < 0.036)
        hold(m,nil,0.7)
        precondition(angles(m).y > stopped.y+0.12)
        if sit {
            // 暂停后的后仰不能抵消低头。低电量下按每秒二十帧采样。
            m.cue(.pause)
            for _ in 0..<30 { m.update(0.05,PerformanceInput(lens:layout.lens,pointer:start)) }
            precondition(angles(m).y < 0 && angles(m).w < 0)
        }
        let scale: Float = 180 / .pi
        print(sit ? "坐姿" : "站姿","八向通过，上下角度",up*scale,down*scale,"两圈最大单帧角差",peak*scale)
    }

    // 正在看磁带、装带或回应点击时，即使鼠标在脚边也不抢视线。
    static func checkFocus() {
        let a = Motion(seed:318), b = Motion(seed:318)
        func compare(_ cue: Cue, _ frames: Int) {
            a.cue(cue); b.cue(cue)
            for _ in 0..<frames {
                a.update(1/60,PerformanceInput())
                b.update(1/60,PerformanceInput(pointer:SIMD2(ActRig.x,0.1)))
                precondition(a.joints["head"] == b.joints["head"] && a.weights == b.weights)
                for i in 0...1 {
                    precondition(a.eyes[i].sight == b.eyes[i].sight && a.eyes[i].aperture == b.eyes[i].aperture)
                }
            }
        }
        a.cue(.browse); b.cue(.browse)
        for slot in 0..<6 { compare(.hover(slot),60) }
        compare(.hover(nil),0)
        compare(.touched,48)
        compare(.choose(3),170)
        print("六盘悬停、触碰回应和装带时，头、表情、双眼逐帧一致")
    }

    // 盒子取舞台命中区的尺寸。两盘只绕 z 转，投影到各自局部轴即可查是否相交。
    static func checkClearance() {
        func radius(_ m: Matrix, _ axis: Four) -> Float {
            let q = abs(m.transpose * axis)
            return 0.7554*q.x + 0.483*q.y + 0.08*q.z
        }
        var closest = Float.infinity
        for frame in 0...1000 {
            let k = Float(frame)/1000
            for t in [StageTape.returned*k, StageTape.returned+(StageTape.replaced-StageTape.returned)*k] {
                for i in 0..<6 {
                    let a = StageTape.exchange(i,t)
                    for j in 0..<6 where i != j {
                        let b = StageTape.open[j]
                        var gap = -Float.infinity
                        for v in [a.columns.0,a.columns.1,b.columns.0,b.columns.1,b.columns.2] {
                            let axis = normalize(v)
                            let d = abs(dot(a.columns.3-b.columns.3,axis))
                            gap = max(gap,d-radius(a,axis)-radius(b,axis))
                        }
                        closest = min(closest,gap)
                    }
                }
            }
        }
        precondition(closest > 0)
        print("换带与静止邻盘的包围盒最小分离量 \(closest)")
    }

    static func checkRefresh() throws {
        let stage = Stage(root: URL(fileURLWithPath: "."), musicPID:{ 42 })
        var sessions = [Bool](), covers = [[String]](), plays = [String]()
        stage.onEvent = { event in
            switch event {
            case .selecting(let active): sessions.append(active)
            case .covers(let page): covers.append(page.missing)
            case .play(let item): plays.append(item.id)
            default: break
            }
        }
        func tape(_ n: Int) -> TapeItem { TapeItem(id:"pl-\(n)",kind:.playlist,name:"🎧 \(n)",artist:"") }
        func advance(_ frames: Int) { for _ in 0..<frames { stage.advance(1/60) } }
        func reach(_ step: Stage.Step) throws {
            for _ in 0..<900 {
                if stage.step == step { return }
                advance(1)
            }
            throw Failure("更新期间未能从 \(stage.step) 到达 \(step)")
        }
        let context = CGContext(data:nil,width:300,height:300,bitsPerComponent:8,bytesPerRow:0,
                                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let art = context?.makeImage() else { throw Failure("无法生成假封面") }
        var list = (0..<13).map(tape)
        stage.setLibrary(list)
        stage.begin(Motion(seed:318),half:8)
        try reach(.browse)
        precondition(sessions == [true] && covers == [list.prefix(6).map(\.id)])
        for item in list.prefix(6) { stage.setCover(art,for:item.id) }
        let first = stage.shelf
        stage.setLibrary(list); advance(2)
        precondition(stage.step == .browse && covers.last == [])
        for i in 0..<6 { precondition(first[i]?.cover != nil && first[i]?.cover === stage.shelf[i]?.cover) }

        // 悬停、按下时连续收到两版，只在松开后换成最后一版。
        stage.point(1)
        list[1] = tape(18); stage.setLibrary(list); advance(60)
        stage.hold(true); stage.point(nil)
        list[1] = tape(19); list[4] = tape(20); stage.setLibrary(list); advance(60)
        precondition(stage.step == .browse && stage.shelf[1]?.id == first[1]?.id)
        stage.hold(false); advance(1)
        var moved = Set<Int>()
        for _ in 0..<45 {
            advance(1)
            for i in 0..<6 where stage.positions[i] != StageTape.open[i] { moved.insert(i) }
            for i in [0,2,3,5] { precondition(first[i]?.cover === stage.shelf[i]?.cover) }
        }
        precondition(stage.step == .browse && moved == [1,4] && stage.positions == StageTape.open)
        precondition(covers.last == ["pl-19","pl-20"] && stage.shelf[1]?.id == "pl-19")
        stage.setCover(art,for:"pl-1")
        precondition(stage.shelf[1]?.cover == nil)

        // 两盘对调时图片跟着走。点运动中的盘不误选，撤销翻页也要撤销排队的回车。
        stage.setCover(art,for:"pl-19"); stage.setCover(art,for:"pl-20")
        let before = stage.shelf
        list.swapAt(1,4); stage.setLibrary(list)
        try reach(.exchange)
        stage.tap(.tape(1)); stage.turn(1); stage.enterKey(); stage.turn(-1)
        try reach(.browse)
        precondition(stage.page == 0 && plays.isEmpty && covers.last == [])
        precondition(stage.shelf[1]?.cover === before[4]?.cover && stage.shelf[4]?.cover === before[1]?.cover)

        // 收拢和摊开时不改贴纸，翻完再按当前页取图。末页消失才往前退。
        stage.turn(1)
        let second = list[6..<12].map(\.id)
        list[7] = tape(21); stage.setLibrary(list)
        try reach(.browse)
        precondition(stage.page == 1 && stage.shelf[1]?.id == "pl-7" && covers.last == second)
        for id in second { stage.setCover(art,for:id) }
        try reach(.exchange); try reach(.browse)
        precondition(stage.page == 1 && stage.shelf[1]?.id == "pl-21" && covers.last == ["pl-21"])
        stage.turn(1); try reach(.deal)
        list.removeLast(); stage.setLibrary(list)
        try reach(.browse)
        precondition(stage.page == 2 && stage.shelf[0]?.id == "pl-12")
        try reach(.exchange); try reach(.browse)
        precondition(stage.page == 1 && covers.last == list[6..<12].map(\.id))

        // 局部换带时能选静止的盘。刚选的盘随后被删，也不能改放同槽的新盘。
        list[8] = tape(25); stage.setLibrary(list)
        try reach(.exchange)
        stage.tap(.tape(1)); try reach(.insert)
        let count = covers.count
        list[7] = tape(22); stage.setLibrary(list)
        try reach(.wait)
        precondition(plays == ["pl-21"] && stage.loaded?.id == "pl-21")
        stage.nowPlaying(NowPlaying(playing:true,title:"🎧",artist:""))
        try reach(.sit)
        precondition(sessions == [true,false] && covers.count == count)
        stage.summon(); try reach(.browse)
        precondition(sessions == [true,false,true] && stage.playing && stage.loaded?.id == "pl-21")
        precondition(covers.last == list[6..<12].map(\.id) + ["pl-21"])
        list[8] = tape(23); stage.setLibrary(list)
        try reach(.exchange)
        list[8] = tape(24); stage.setLibrary(list)
        stage.dismiss(); try reach(.idle)
        precondition(sessions == [true,false,true,false] && stage.playing && plays.count == 1)
        stage.begin(Motion(seed:319),half:8)
        precondition(stage.page == 1 && stage.shelf[2]?.id == "pl-24" && covers.last == list[6..<12].map(\.id) + ["pl-21"])
        stage.dismiss(); try reach(.idle)
        print("局部换带通过，覆盖图像复用、按住、悬停、更新合并、途中翻页、末页缩减、装盘、收起与再叫出")
    }

    @MainActor final class Timeline {
        var pid: pid_t? = 42
        lazy var stage = Stage(root:URL(fileURLWithPath:"."),musicPID:{ [weak self] in self?.pid })
        var plays = [String](), actions = [String](), pages = [CoverPage]()
        static func tapes(_ range: Range<Int>) -> [TapeItem] {
            range.map { TapeItem(id:"pl-\($0)",kind:.playlist,name:"测试 \($0)",artist:"") }
        }
        init(_ count: Int = 12) throws {
            stage.onEvent = { [weak self] event in
                guard let self else { return }
                switch event {
                case .play(let item): plays.append(item.id)
                case .fix(let action): actions.append(action ?? "nil")
                case .covers(let page): pages.append(page)
                default: break
                }
            }
            stage.setLibrary(Self.tapes(0..<count))
            stage.begin(Motion(seed:7),half:22)
            try reach(.browse)
        }
        func advance(_ frames: Int) { for _ in 0..<frames { stage.advance(1/60) } }
        func reach(_ target: Stage.Step) throws {
            for _ in 0..<900 where stage.step != target { advance(1) }
            if stage.step != target { throw Failure("未能从 \(stage.step) 到达 \(target)") }
        }
    }

    static func image() throws -> CGImage {
        guard let image = CGContext(data:nil,width:2,height:2,bitsPerComponent:8,bytesPerRow:8,
                                    space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        else { throw Failure("无法生成假封面") }
        return image
    }

    static func checkQueuedReturn() throws {
        var failures = 0
        for empty in [false,true] {
            let test = try Timeline(), stage = test.stage
            stage.turn(1); try test.reach(.deal); test.advance(44)
            precondition(stage.step == .deal && stage.shelf[0]?.id == "pl-6")
            stage.enterKey()
            stage.setLibrary(empty ? [] : Timeline.tapes(20..<32))
            if empty { stage.notice(Notice(text:"测试",button:"打开",action:"music")) }
            test.advance(300)
            print("M4 展带第 44 帧回车，换\(empty ? "空库" : "新库")后播放 \(test.plays)，提示动作 \(test.actions)")
            if !test.plays.isEmpty || !test.actions.isEmpty || stage.step != .browse ||
                stage.shelf[0]?.id != (empty ? nil : "pl-26") { failures += 1 }
        }
        if failures > 0 { throw Failure("换库仍消费旧回车，失败 \(failures) 项") }
        for quit in [false,true] {
            let test = try Timeline(), stage = test.stage
            stage.turn(1); stage.enterKey()
            var replies = 0
            if quit { stage.quit { replies += 1 } } else { stage.dismiss() }
            try test.reach(.idle)
            precondition(test.plays.isEmpty && test.actions.isEmpty && replies == (quit ? 1 : 0))
        }
        let test = try Timeline(18), stage = test.stage
        stage.turn(1); stage.turn(1); stage.enterKey()
        try test.reach(.deal)
        let art = try image()
        stage.setCover(art,for:"pl-12")
        try test.reach(.wait)
        precondition(test.plays == ["pl-12"] && stage.loaded?.cover === art)
        // 目标页只剩仓里的磁带。排队回车不能打开提示。
        try test.reach(.sit)
        stage.setLibrary(Timeline.tapes(0..<13))
        stage.summon(); try test.reach(.browse)
        stage.turn(-1); try test.reach(.browse)
        stage.notice(Notice(text:"测试",button:"打开",action:"music"))
        stage.turn(1); stage.enterKey(); test.advance(220)
        precondition(test.plays.count == 1 && test.actions.isEmpty && stage.step == .browse)
    }

    // 提示要贴近帽顶或磁带，不出窗口，也不压到浣熊。屏幕四角各放一次。
    static func checkBubble() throws {
        let size = NSSize(width:180,height:32), screen = NSRect(x:0,y:0,width:1440,height:900)
        for place in [nil,CGPoint(x:0.1,y:0.1),CGPoint(x:0.9,y:0.95),CGPoint(x:0.05,y:0.95),CGPoint(x:0.5,y:0.5)] {
            let test = try Timeline(), stage = test.stage, layout = StageLayout(screen,2,position:place)
            layout.place(stage.motion)
            stage.notice(Notice(text:"测试",button:"换一盘",action:"choose"))
            func check(_ step: Stage.Step) {
                let rect = layout.frame(stage), box = layout.bubble(stage,in:rect,size:size)
                precondition(NSRect(origin:.zero,size:rect.size).contains(box),"提示出了窗口 \(step)")
                let ground = layout.origin(layout.root(stage)).y-rect.minY
                let unit = layout.ppu*CGFloat(layout.root(stage).columns.0.x)
                let hat = ground+(CGFloat(stage.motion.joints["head"]!.columns.3.y)+0.9)*unit
                let gap = box.minY > ground ? box.minY-hat : ground-box.maxY
                print("提示 \(step)  离\(box.minY > ground ? "帽顶" : "地面") \(Int(gap)) 点")
                if step != .browse { precondition(gap > 0 && gap < 34,"提示离得不对 \(step) \(gap)") }
            }
            check(.browse)
            stage.select(0)
            for step in [Stage.Step.wait,.park,.sit] { try test.reach(step); check(step) }
        }
    }

    static func checkMusicClosed() throws {
        for swap in [false,true] {
            let test = try Timeline(), stage = test.stage
            stage.select(0)
            if swap {
                try test.reach(.sit)
                stage.summon(); try test.reach(.browse)
                stage.select(1)
            }
            test.advance(12)
            precondition(stage.step == (swap ? .swap : .insert))
            test.plays.removeAll()
            test.pid = nil
            stage.musicClosed(42)
            if swap { stage.ended() }
            try test.reach(.browse)
            precondition(test.plays.isEmpty && stage.loaded == nil && !stage.loadingSong)
            // 原本没开或已换进程时，迟到的退出通知不能撤掉主动选择。
            if swap { test.pid = 73 }
            stage.select(2); stage.musicClosed(42)
            try test.reach(.wait)
            precondition(test.plays == ["pl-2"])
        }
        let test = try Timeline(), stage = test.stage
        stage.turn(1); stage.enterKey(); stage.musicClosed(42); test.advance(300)
        precondition(stage.step == .browse && test.plays.isEmpty)
        stage.select(1); test.advance(12); test.pid = nil
        try test.reach(.browse)
        precondition(test.plays.isEmpty && stage.loaded == nil)
        test.pid = 73
        stage.select(1); stage.dismiss(); try test.reach(.idle)
        precondition(test.plays == ["pl-7"])
        print("V1 装带和换盘第 12 帧关闭均无播放请求，迟到通知、主动再选和普通收起通过")
    }

    static func checkCoverDelivery() throws {
        let first = try image(), next = try image()
        for sameIDs in [false,true] {
            let test = try Timeline(), stage = test.stage
            let clock = StubClock(), music = StubMusic()
            let library = AppLibrary(music:music,stage:stage,notes:AppNotices(stage,clock),clock:clock,store:nil)
            stage.onEvent = { [weak test, weak library] event in
                switch event {
                case .selecting(let active): library?.selecting(active)
                case .covers(let page): test?.pages.append(page); library?.request(page)
                default: break
                }
            }
            defer { stage.onEvent = nil; library.shutdown() }
            func waitForShelf() throws {
                let until = Date().addingTimeInterval(4)
                while library.reading {
                    if Date() > until { throw Failure("模拟资料库超时") }
                    RunLoop.main.run(until:Date().addingTimeInterval(0.002))
                }
            }
            library.setActive(true)
            stage.select(0); test.advance(12)
            let list = Timeline.tapes(sameIDs ? 0..<12 : 20..<32)
            let rows = list.map { "{\"id\":\"\($0.id)\",\"kind\":\"playlist\",\"name\":\"测试\",\"count\":1}" }
            music.libraryReply = ("{\"items\":[" + rows.joined(separator:",") + "]}",true)
            music.getArt = { _, reply in reply(next) }
            library.refresh(); try waitForShelf(); clock.advance(0.4)
            // 模拟老请求先回来，落页后必须再按新名单补齐。
            for item in list.prefix(6) { stage.setCover(first,for:item.id) }
            try test.reach(.sit)
            precondition(test.pages.count == 1 && music.artIDs.isEmpty)
            stage.summon(); try waitForShelf(); try test.reach(.browse)
            clock.advance(0.4)
            guard let page = test.pages.last else { throw Failure("回选时未请求封面") }
            let ids = list.prefix(6).map(\.id) + (sameIDs ? [] : ["pl-0"])
            precondition(page.recheck && page.visible == ids && page.missing == (sameIDs ? [] : ids))
            precondition(music.refreshedIDs == list.prefix(6).map(\.id))
            precondition(stage.shelf.allSatisfy { $0?.cover === next })
            if sameIDs { precondition(stage.loaded?.cover === next) }
            clock.advance(2)
            precondition(music.artIDs.count == 6)
            stage.setCover(nil,for:"pl-0")
            precondition(stage.loaded?.cover == nil && (!sameIDs || stage.shelf[0]?.cover == nil))
            stage.turn(1); try test.reach(.browse)
            precondition(test.pages.last?.recheck == false && test.pages.last?.visible.count == 7)
        }
        let large = try Timeline(50_001)
        large.stage.turn(-1); try large.reach(.browse)
        precondition(large.stage.page == 8333 && large.pages.last?.visible.count == 3)
        large.stage.dismiss(); try large.reach(.idle)
        precondition(large.stage.shelf.allSatisfy { $0 == nil })
        // 带图样片在换页前收到更新，收起后再次叫出也不能留下旧图。
        let preload = try Timeline()
        var rows = Timeline.tapes(20..<32)
        for i in rows.indices { rows[i].cover = first }
        preload.stage.setLibrary(rows)
        try preload.reach(.exchange); try preload.reach(.browse)
        precondition(preload.stage.shelf.allSatisfy { $0?.cover === first })
        preload.stage.hold(true); preload.stage.setLibrary(rows)
        preload.stage.dismiss(); try preload.reach(.idle)
        preload.stage.begin(Motion(seed:8),half:22)
        precondition(preload.pages.last?.missing == rows.prefix(6).map(\.id))
        print("V2 装带时未提前取图，回选新编号 6/6、同编号可选 5/5，含仓位最多 7 图，50001 盘末页 3 盘")
    }

    // 摊开磁带后没人理，满十五秒就收好、缩小、坐回车上。再点一下，磁带重新摊开。
    static func checkIdle() throws {
        func count(_ test: Timeline) -> Double {
            var frames = 0
            while test.stage.step == .browse && frames < 3600 { test.advance(1); frames += 1 }
            return Double(frames)/60
        }
        func rested(_ test: Timeline) throws {
            let stage = test.stage, half = stage.motion.halfWidth
            try test.reach(.sit)
            let root = stage.motion.car.root.columns
            precondition(stage.motion.seated && stage.mode == .corner && root.0.x == ActFlow.parkScale)
            precondition(abs(root.3.x-(half-Float(ActFlow.parkInset))) < 0.02 && stage.motion.car.lid == 0)
            test.advance(1800)
            precondition(stage.step == .sit && stage.motion.seated,"坐下以后不该自己动")
        }
        // 从没选过带。连着来两轮，浣熊和车都点一次。
        let first = try Timeline()
        for hit in [StageHit.actor,.car] {
            let wait = count(first)
            precondition(abs(wait-Stage.patience) < 0.05,"等了 \(wait) 秒")
            try rested(first)
            precondition(first.stage.loaded == nil && !first.stage.playing && first.plays.isEmpty)
            first.stage.tap(hit)
            try first.reach(.browse)
            precondition(first.stage.positions == StageTape.open && first.stage.motion.car.root.columns.0.x == 1)
        }
        first.stage.select(2); try first.reach(.wait)
        precondition(first.plays == ["pl-2"])

        // 每种操作都从头数。按住不放时不数。
        let busy = try Timeline(), stage = busy.stage
        let actions: [(String,() -> Void)] = [
            ("鼠标",{ stage.touch() }), ("点浣熊",{ stage.tap(.actor) }), ("按键",{ _ = stage.key(0) }),
            ("切新春",{ stage.setFestival(true) }), ("拖动",{ stage.hold(true); busy.advance(1200); stage.hold(false) })
        ]
        for (name,act) in actions {
            busy.advance(870)
            precondition(stage.step == .browse)
            act()
            busy.advance(870)
            precondition(stage.step == .browse,"\(name) 没有重新数秒")
            stage.touch()
        }
        busy.advance(870); stage.turn(1); try busy.reach(.browse)
        precondition(abs(count(busy)-Stage.patience) < 0.05 && stage.page == 1)
        // 正往回收时又叫它，照样摊开。收到一半收起，也能走完。
        stage.summon(); try busy.reach(.reopen); try busy.reach(.browse)
        precondition(abs(count(busy)-Stage.patience) < 0.05)
        try busy.reach(.park); busy.advance(20)
        stage.dismiss(); try busy.reach(.idle)

        // 放着歌回来换带，没选就坐回去接着听。暂停着的也坐回去，继续播放时不重新上车。
        for paused in [false,true] {
            let test = try Timeline(), stage = test.stage
            stage.select(0); try test.reach(.wait)
            stage.nowPlaying(NowPlaying(playing:true,title:"测试",artist:""))
            try test.reach(.sit)
            stage.summon(); try test.reach(.browse)
            if paused { stage.nowPlaying(NowPlaying(playing:false,title:"测试",artist:"")) }
            precondition(abs(count(test)-Stage.patience) < 0.05)
            try rested(test)
            precondition(stage.playing != paused && stage.loaded?.id == "pl-0" && test.plays.count == 1)
            stage.nowPlaying(NowPlaying(playing:true,title:"测试",artist:""))
            test.advance(2)
            precondition(stage.step == .sit && stage.motion.seated)
            stage.dismiss(); try test.reach(.idle)
        }

        // 站着放烟花时不数，演完从头数。
        let party = try Timeline()
        party.stage.setFestival(true,switched:true)
        party.advance(60)
        precondition(party.stage.fireworkActive)
        for _ in 0..<3600 where party.stage.fireworkActive { party.advance(1); precondition(party.stage.step == .browse) }
        precondition(abs(count(party)-Stage.patience) < 0.05)

        // 资料库还没读完时不数。读完再从头数。
        let slow = Stage(root:URL(fileURLWithPath:"."),musicPID:{ nil })
        slow.begin(Motion(seed:9),half:22)
        for _ in 0..<3000 { slow.advance(1/60) }
        precondition(slow.step == .browse)
        slow.setLibrary(Timeline.tapes(0..<6))
        var left = 0
        while slow.step != .pack && left < 3600 { slow.advance(1/60); left += 1 }
        precondition(abs(Double(left)/60-Stage.patience) < 1.5,"读完库后等了 \(Double(left)/60) 秒")
        // 坐着没放歌时退出。
        for _ in 0..<900 where slow.step != .sit { slow.advance(1/60) }
        var replies = 0
        slow.quit { replies += 1 }
        for _ in 0..<900 where slow.step != .idle { slow.advance(1/60) }
        precondition(replies == 1)
        print("没人选带通过，满十五秒收好坐下、再点再摊开、五种操作重新数秒、放歌和暂停时坐回去、放烟花和读库时不数")
    }

    static func main() throws {
        checkShake()
        try checkDizzy()
        checkDizzyLayout()
        checkFirework()
        try checkCursor(false)
        try checkCursor(true)
        checkFocus()
        try checkBubble()
        try checkQueuedReturn()
        try checkIdle()
        try checkMusicClosed()
        try checkCoverDelivery()
        checkClearance()
        try checkRefresh()
        let stage = Stage(root: URL(fileURLWithPath: "."), musicPID:{ 42 })
        let clock = StubClock(), audio = StubAudio(), music = StubMusic()
        let app = App(stage: stage, music: music, audio: audio, appearance: Appearance(defaults: StubDefaults()),
                      store: nil, clock: clock)
        let records = (0..<13).map { "{\"id\":\"pl-\($0)\",\"kind\":\"playlist\",\"name\":\"💿\",\"count\":2}" }
        music.libraryReply = ("{\"signature\":\"original\",\"items\":[" + records.joined(separator: ",") + "]}", true)
        func waitForShelf() throws {
            let limit = Date().addingTimeInterval(3)
            while app.library.reading {
                if Date() > limit { throw Failure("读库未完成") }
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            }
        }
        func advance(_ frames: Int) {
            for _ in 0..<frames {
                clock.advance(1/60)
                stage.advance(1/60)
            }
        }
        func reach(_ step: Stage.Step) throws {
            for _ in 0..<900 {
                if stage.step == step { return }
                advance(1)
            }
            throw Failure("未能从 \(stage.step) 到达 \(step)")
        }
        app.start(atLogin: true)
        app.refresh()
        try waitForShelf()
        app.toggleFestival()
        stage.begin(Motion(seed: 123), half: 8)
        try waitForShelf()
        try reach(.browse)
        precondition(stage.festival && app.shown && stage.available(0) && music.artIDs.count == 6)
        // 刚轻查完就换一盘。用比实测稍长的脚本延迟，连同动作一起计时。
        music.holdProbe = true
        advance(190)
        precondition(music.probeAnswers.count == 1)
        music.probeAnswers[0]("original")
        let start = clock.now
        advance(181)
        precondition(music.probeAnswers.count == 2)
        music.holdRead = true
        advance(12)
        music.probeAnswers[1]("changed")
        var changed = records
        changed[2] = #"{"id":"pl-E","kind":"playlist","name":"新选集","count":2}"#
        advance(42)
        music.readAnswers[0]("{\"signature\":\"changed\",\"items\":[" + changed.joined(separator: ",") + "]}",true)
        try waitForShelf()
        try reach(.exchange); try reach(.browse)
        precondition(stage.shelf[2]?.id == "pl-E" && clock.now-start < 5)
        print("模拟轻查 0.2 秒、读库 0.7 秒，从资料变动到新盘升起共 \(clock.now-start) 秒")
        music.holdRead = false; music.holdProbe = false
        app.refresh(); try waitForShelf()
        try reach(.exchange); try reach(.browse)
        stage.turn(-1); try reach(.browse)
        precondition(stage.page == 2 && stage.available(0) && !stage.available(1) && music.artIDs.last == "pl-12")
        stage.turn(1); stage.enterKey()
        try reach(.insert)
        app.refresh()
        try waitForShelf()
        try reach(.sit)
        precondition(audio.active && stage.playing && stage.mode == .corner && stage.loaded?.id == "pl-0")
        stage.receive(Pulse(level: 0.6, energy: 0.3, live: true))
        advance(1)
        precondition(stage.motion.pulse.live)
        stage.press(0); advance(16)
        music.info = Playback(state: .paused, position: 3, owned: true)
        stage.press(1); advance(16)
        precondition(!stage.playing && !audio.active)
        music.info = Playback(state: .playing, title: "下一首", position: 1, owned: true)
        stage.press(2); advance(16)
        precondition(stage.playing && audio.active && music.commands == ["previous track", "playpause", "next track"])
        stage.summon()
        try reach(.browse)
        precondition(!stage.available(0) && stage.available(1))
        let prior = music.artIDs.count
        stage.turn(1); try reach(.browse)
        let requested = Array(music.artIDs.dropFirst(prior))
        let page = (6...11).map { "pl-\($0)" }
        precondition(requested == page || requested == page + ["pl-0"])
        stage.select(1); try reach(.sit)
        precondition(stage.loaded?.id == "pl-7")
        music.info = Playback(state: .stopped)
        app.playback.changed(.stopped)
        try reach(.browse)
        precondition(stage.loaded == nil && stage.note?.text == L("finished") && !audio.active)
        music.playReply = ("removed", false)
        stage.enterKey(); try reach(.insert); try reach(.browse)
        precondition(stage.loaded == nil && stage.note?.action == "reload")
        stage.setLowPower(true)
        precondition(stage.fps == 30)
        stage.dismiss()
        try reach(.idle)
        precondition(stage.mode == .hidden && !app.shown && !audio.active && stage.motion == nil)
        var done = false
        app.beginQuit { done = true }
        precondition(done)
        print("原生动作和舞台无窗口联测通过，覆盖新春、翻页、末页、回车、刷新、装盘、接拍、三个按钮、换盘、播完、删歌、低电量、收起与退出")
    }
}
