// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import simd

// 输入是鼠标相对眼睛的偏移。两个手势分别计分，画圈经过左右两侧不会加两次。
struct ActShake {
    private struct Meter {
        var value = 0.0, last = -Double.infinity
        func read(_ time: Double) -> Double {
            max(0,value - max(0,time-last-0.28)*0.6)
        }
        mutating func raise(to amount: Double, at time: Double) {
            if amount > read(time) {
                value = min(1,amount)
                last = time
            }
        }
    }
    private var shake = Meter(), circle = Meter()
    private var previous: SIMD2<Float>?
    private var stamp = -Double.infinity
    private var side: Float = 0
    private var crossed = 0.0, returned = 0.0
    private var angle = 0.0, started = 0.0, laps = 0

    mutating func reset() { self = ActShake() }
    mutating func level(at time: Double) -> Float {
        Float(max(shake.read(time),circle.read(time)))
    }

    mutating func sample(_ point: SIMD2<Float>?, at time: Double) {
        guard time.isFinite, time > stamp, point != previous else { return }
        let start = stamp
        stamp = time
        guard let p = point, simd_length_squared(p) <= 6.76 else {
            previous = nil
            return
        }
        defer { previous = p }
        let edge: Float = 0.46
        guard let q = previous, time-start <= 0.22 else {
            side = abs(p.x) >= edge && abs(p.y) <= 1.3 ? (p.x < 0 ? -1 : 1) : 0
            crossed = time
            returned = -Double.infinity
            beginCircle(at:time)
            return
        }
        // 跨过脸的两边才算换向。插值还原越线时刻，用一次完整往返判断频率。
        if abs(p.y) > 1.3 { side = 0 }
        else if abs(p.x) >= edge && p.x*side <= 0 {
            let next: Float = p.x < 0 ? -1 : 1
            let t = p.x == q.x ? time : start+(time-start)*Double(simd_clamp((edge*next-q.x)/(p.x-q.x),0,1))
            if side == 0 || t-crossed < 0.04 { returned = -Double.infinity }
            else {
                // 首个半程用来认方向，其后 11 次快速换向约为 3 赫兹晃两秒。
                if t-returned <= 0.35 { shake.raise(to:shake.read(time)+1.0/11,at:time) }
                returned = crossed
            }
            crossed = t
            side = next
        }
        // 穿过圆心时极角会跳半圈。略过中心，按有向角累积，往返的小弧会互相抵消。
        guard simd_length_squared(p) >= 0.16, simd_length_squared(q) >= 0.16, time-started <= 1.16 else {
            beginCircle(at:time)
            return
        }
        let turn = atan2(Double(q.x*p.y-q.y*p.x),Double(simd_dot(q,p)))
        guard abs(turn) <= 1.65 else { beginCircle(at:time); return }
        angle += turn
        if abs(angle) >= 2*Double.pi-0.00001 {
            laps += 1
            started = time
            angle -= angle.sign == .plus ? 2*Double.pi : -2*Double.pi
        }
        // 有一整圈后连续更新，未画完就折返的弧不累计。
        if laps > 0 {
            circle.raise(to:(Double(laps)+abs(angle)/(2*Double.pi))/3,at:time)
        }
    }
    private mutating func beginCircle(at time: Double) {
        started = time
        angle = 0
        laps = 0
    }
}
