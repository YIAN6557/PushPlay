// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import Foundation
import simd

// 坐稳、脚落地、跳回坐垫是三个可以交还给原路线的时刻。
struct ActDizzy {
    static let impact: Float = 2.18, jump: Float = 5.98, standRide: Float = 1.03
    static let landed = jump + ActRig.land - standRide
    private(set) var time: Float?
    private var stop: Float?
    private(set) var release: Float = 1
    private(set) var warning: Float = 0, recovery: Float = 1
    private var armed = false
    var level: Float = 0

    var weight: Float {
        guard let t = time else { return 0 }
        return release * actPeak(t,0,0.38,Self.jump-0.31,Self.jump)
    }

    mutating func begin() {
        time = 0
        stop = nil
        release = 1
        armed = false
        level = 0
    }
    mutating func interrupt() {
        guard let t = time, stop == nil else { return }
        if t < 1.35 { stop = t }
        else if t < Self.jump { stop = max(3.86,t) }
        else { stop = Self.landed }
    }

    mutating func advance(_ dt: Float, _ ride: inout Float) {
        guard time != nil || armed || level > 0.5 || warning > 0 || recovery < 1 else { return }
        if level > 0.5 { armed = true }
        if armed && level < 0.5 {
            recovery = 0
            armed = false
        }
        if recovery < 1 { recovery = min(1,recovery+dt) }
        let target: Float = level > 0.5 ? 0.29+0.71*actRamp(0.5,1,level) : 0
        warning += (target-warning)*(1-exp(-dt*10))
        if target == 0 && warning < 0.001 { warning = 0 }
        guard var t = time else { return }
        if let stop, stop < Self.jump {
            t = min(stop,t+dt*1.65)
            if t == stop { release = max(0,release-dt/0.31) }
        } else { t += dt }
        // 空中不倒放。落地后两脚对准原有绕车路线的最后一站。
        if t >= 1.75 { ride = min(ActRig.land,Self.standRide+max(0,t-Self.jump)) }
        if t >= Self.landed { ride = ActRig.land }
        time = release == 0 || t >= Self.landed+0.2 ? nil : t
    }

    var bump: Float {
        guard let t = time else { return 0 }
        let u = max(0,t-1.53)
        return -0.76*sin(u*22)*pow(max(0,1-u/0.61),2)
    }
}
