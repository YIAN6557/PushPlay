// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit
import simd

@MainActor func dizzyLayoutStage(_ layout: StageLayout) -> Stage {
    let stage = Stage(root:URL(fileURLWithPath:"."),musicPID:{ nil })
    stage.onEvent = { [weak stage] event in
        if case .play = event { stage?.nowPlaying(NowPlaying(playing:true,title:"夜间列车",artist:"")) }
    }
    stage.setLibrary((0..<6).map { TapeItem(id:"m\($0)",kind:.playlist,name:"测试 \($0)",artist:"") })
    stage.begin(Motion(seed:4387),half:layout.half,layout:layout)
    for _ in 0..<1500 where stage.step != .sit {
        if stage.step == .browse { stage.select(3) }
        stage.advance(1/60)
    }
    precondition(stage.step == .sit && stage.motion.seated)
    return stage
}

@MainActor func checkDizzyLayout() {
    let note = Notice(text:"提示",button:"继续",action:"ok"), box = NSSize(width:245,height:52)
    let positions = [(0,0),(1,0),(0,1),(1,1),(0,2),(1,2),(2,0),(2,1)]
    var checked = 0
    for (n,pair) in positions.enumerated() {
        let size: CGSize = [CGSize(width:1024,height:661),CGSize(width:1512,height:899),
                            CGSize(width:900,height:1300),CGSize(width:2560,height:1560)][n%4]
        let screen = NSRect(origin:CGPoint(x:-size.width+19,y:-103),size:size)
        let x = pair.0 == 2 ? 0.5 : CGFloat(pair.0), y = pair.1 == 2 ? 0.5 : CGFloat(pair.1)
        let layout = StageLayout(screen,n%2 == 0 ? 1 : 2,position:CGPoint(x:x,y:y))
        let stage = dizzyLayoutStage(layout)
        stage.setFestival(n%2 == 0)
        let motion = stage.motion!, at = layout.origin(motion.car.root)
        precondition(StageStars(motion) == nil)
        stage.startDizzy()
        let compact = layout.frame(stage)
        stage.notice(note)
        let expanded = layout.frame(stage)
        let dt = 1.0/Double([20,30,60][n%3])
        var sawGround = false
        for _ in 0..<Int(8/dt) {
            stage.advance(dt)
            guard let t = motion.dizzyTime else { break }
            precondition(stage.step == .sit && layout.origin(motion.car.root) == at)
            for shown in [false,true] {
                stage.notice(shown ? note : nil)
                let rect = layout.frame(stage)
                precondition(rect == (shown ? expanded : compact) && screen.contains(rect),"途中重建或画布越界")
                let view = layout.view(rect,root:motion.car.root)
                let bubble = shown ? layout.bubble(stage,in:rect,size:box) : .null
                let canvas = NSRect(origin:.zero,size:rect.size)
                if shown { precondition(canvas.contains(bubble)) }
                func check(_ p: Four, _ radius: Float = 0, actor: Bool = false) {
                    let q = view.project(p)
                    let r = CGFloat(radius*view.camera.w)*rect.height/CGFloat(view.height)
                    let point = CGPoint(x:CGFloat(q.x)*rect.width/CGFloat(view.width),
                                        y:rect.height-CGFloat(q.y)*rect.height/CGFloat(view.height))
                    let bounds = CGRect(origin:point,size:.zero).insetBy(dx:-r,dy:-r)
                    precondition(canvas.contains(bounds),"动作越界 \(t) \(p) \(bounds) \(canvas)")
                    precondition(!bubble.intersects(bounds),"气泡遮挡 \(t) \(p) \(bounds) \(bubble)")
                    if actor { precondition(stage.pick(q,in:view) == .actor,"误点按钮或车身 \(t) \(p)") }
                }
                let grounded = (2.28...3.06).contains(t)
                sawGround = sawGround || grounded
                check(motion.joints["head"]! * Four(0,0.54,0,1),0.64,actor:true)
                check(motion.joints["hip"]!.columns.3,0.14,actor:grounded)
                for side in ActRig.sides {
                    check(motion.joints["foot_"+side]!.columns.3,0.085,actor:grounded)
                    check(motion.joints["hand_"+side]!.columns.3,0.06,actor:grounded)
                }
                if let stars = StageStars(motion) {
                    precondition(t < 3.12)
                    for i in 0..<StageStars.count {
                        guard let m = stars.pose(i) else { continue }
                        for j in 0..<5 {
                            let a = Float(j)*(2 * .pi/5)
                            check(m * Four(-sin(a),cos(a),0,1),0.005)
                        }
                    }
                } else { precondition(t <= 0 || t >= 3.12) }
                checked += 1
            }
        }
        precondition(sawGround && motion.dizzyTime == nil && StageStars(motion) == nil && motion.seated)
    }
    print("晃晕四角与四边、原点、点击、气泡及星星通过，共",checked,"次")
}
