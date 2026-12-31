// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit
import simd

// 切到新春版的那一次烟花。舞台管什么时候演、给谁让位和画布要多大，浣熊怎么演在动作层。
@MainActor extension Stage {
    enum FireworkDue { case seat, any }
    // 画布要盖住的范围，按车的单位量。
    struct FireworkBox { let left, right, height: CGFloat }

    var fireworkActive: Bool { show != nil || motion?.fireworkTime != nil }

    // 坐着听歌时马上演。站在车边选带时等手上空了再演。藏着时切换的，等下次坐好。
    func tryFirework() {
        guard let due = fireworkDue, festival, let motion, show == nil, !busy,
              motion.fireworkTime == nil, motion.dizzyTime == nil,
              !pendingHide, !pendingOpen, !pendingEnd else { return }
        if step == .sit {
            guard motion.seated, motion.seatedTime >= 0.6 else { return }
            startFirework(seat:true)
        } else if step == .browse && due == .any {
            // 从车把出发只往左边去。左边放不下时不绕车跑，等坐好再演。
            guard motion.standing, age >= 0.5, hover == nil,
                  window?.overTape != true, fireworkRoom().side < 0 else { return }
            startFirework(seat:false)
        }
    }

    private static let nearLeft: Float = 5.85, nearRight: Float = 6.3
    // 量出车两侧和上方还剩多少地方。没有屏幕信息时按够用算。
    // 鞭炮放在离屏幕边更远的一侧，一样远时放在车把这边。
    private func fireworkRoom() -> (side: Float, left: Float, right: Float, up: Float) {
        var left: Float = 14, right: Float = 14, up: Float = 9.2
        if let layout {
            let root = motion.car.root, at = layout.origin(root)
            let unit = layout.ppu*CGFloat(root.columns.0.x)
            left = Float((at.x-layout.area.minX)/unit)
            right = Float((layout.area.maxX-at.x)/unit)
            up = Float((layout.area.maxY-at.y)/unit)
        }
        return (left-Self.nearLeft >= right-Self.nearRight ? -1 : 1,left,right,up)
    }

    private func startFirework(seat: Bool) {
        let (side,left,right,up) = fireworkRoom()
        let ground = Vec(side < 0 ? -Self.nearLeft : Self.nearRight,0,0.9)
        let behind = (side < 0 ? left : right)-abs(ground.x)
        let ahead = (side < 0 ? right : left)+abs(ground.x)
        let back = max(0.1,min(1,behind-0.1))
        var plan = ActFirework.Plan(side:side,seat:seat,ground:ground)
        let fire = Firework(ground:ground,width:min(12,ahead+back),height:max(1,min(9,up-0.2)),side:-side,
                            seed:fireworkSeed ?? .random(in:.min ... .max),fuseDuration:plan.fuse,backRoom:back)
        plan.scale = fire.scale
        plan.shells = fire.shells.map { ($0.launch,$0.burst,$0.center) }
        motion.startFirework(plan)
        guard motion.fireworkTime != nil else { return }
        resetShake()
        fireworkDue = nil
        show = fire
        showTime = 0
        showStop = nil
        let far = CGFloat(abs(ground.x)+back)+0.3, reach = CGFloat(fire.width-back-abs(ground.x))+0.25
        fireworkBox = FireworkBox(left:side < 0 ? far : reach,right:side < 0 ? reach : far,height:CGFloat(fire.height)+0.3)
    }

    // 任何打断都走这里。烟花照约定在 0.3 秒内收掉，浣熊自己跑回去。
    func stopFirework() {
        motion?.interruptFirework()
        if show != nil && showStop == nil { showStop = showTime }
    }
    func clearFirework() {
        show = nil
        showStop = nil
        fireworkBox = nil
    }
    func advanceFirework(_ tick: Double) {
        guard let show, let motion else { return }
        showTime += Float(tick)
        let lit = motion.fireworkPlan.lit
        let over = show.sample(time:showTime-lit,stop:showStop.map { $0-lit }) == nil
        // 等它坐回去再收画布，窗口只变一次。
        if over && motion.fireworkTime == nil && (motion.seated || step != .sit) { clearFirework() }
    }

    // 这一帧的道具和烟花。筒落地以前跟着手，落地以后停在约定的地面点。
    var fireworkSample: Firework.Sample? {
        guard let show, let motion else { return nil }
        let plan = motion.fireworkPlan
        guard var sample = show.sample(time:showTime-plan.lit,stop:showStop.map { $0-plan.lit }) else { return nil }
        let props = motion.fireworkTime == nil ? nil : motion.props
        if min(showTime,showStop ?? .infinity) < plan.arrive+FireworkPose.set { sample.barrel = props?.barrel }
        sample.incense = props?.incense
        sample.incenseOpacity = props?.glow ?? 0
        return sample
    }
}
