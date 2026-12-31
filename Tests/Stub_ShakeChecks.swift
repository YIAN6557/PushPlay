// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import simd

func checkShake() {
    typealias Point = SIMD2<Float>
    typealias Path = (Double) -> Point?
    let tau = 2*Double.pi, base = 1_789_012.35
    func wave(_ rate: Double, _ t: Double) -> Point {
        Point(1.1*Float(sin(tau*rate*t)),0.08*Float(cos(3*t)))
    }
    func loop(_ rate: Double, _ t: Double) -> Point {
        Point(Float(cos(tau*rate*t)),Float(sin(tau*rate*t)))
    }
    // 事件钟和画面钟分开。低电量也要能接住一帧里的多次移动。
    func trace(_ seconds: Double, _ fps: Int, _ hz: Int, _ path: Path) -> (peak: Float, warning: Double, full: Double) {
        var gesture = ActShake(), peak: Float = 0
        var warning = Double.infinity, full = Double.infinity, event = 0
        for frame in 0...Int(seconds*Double(fps)) {
            while event*fps <= frame*hz {
                let t = Double(event)/Double(hz)
                gesture.sample(path(t),at:base+t)
                event += 1
            }
            let t = Double(frame)/Double(fps), value = gesture.level(at:base+t)
            precondition((0...1).contains(value))
            if value > 0.5 { warning = min(warning,t) }
            if value == 1 { full = min(full,t) }
            peak = max(peak,value)
        }
        return (peak,warning,full)
    }

    for fps in [20,30,60] {
        for hz in [fps,125] {
            let swing = trace(3,fps,hz) { wave(3,$0) }
            let fast = trace(3,fps,hz) { wave(4.5,$0) }
            precondition((1.98...2.08).contains(swing.full) && (1.15...1.28).contains(swing.warning))
            precondition((1.25...1.55).contains(fast.full))
            for rate in [-1.5,1.5] {
                let round = trace(3,fps,hz) { loop(rate,$0) }
                precondition((1.98...2.06).contains(round.full) && (0.98...1.1).contains(round.warning))
            }
            // 模拟缩小后的手绘椭圆，中心略偏，按屏幕整点量化。
            let oval = trace(4,fps,hz) { t in
                let p = loop(1.12,t)*Point(0.86,1.31)+Point(0.16,0.08)
                return (p*18).rounded(.toNearestOrAwayFromZero)/18
            }
            precondition((2.6...2.82).contains(oval.full))
            print("晃晕 \(fps) 帧、每秒 \(hz) 点，左右预兆/满",swing.warning,swing.full,"椭圆满",oval.full)
        }
        let ordinary: [(String,Path)] = [
            ("慢逗", { wave(1.3,$0) }), ("略快地逗", { wave(2.8,$0) }),
            ("单次横穿", { Point(Float(22*$0-5),0) }),
            ("快速点头", { Point(0,wave(3.5,$0).x) }),
            ("只在脸一侧", { wave(3.6,$0)+Point(1.26,0) }),
            ("中心小抖", { loop(4,$0)*0.2 }),
            ("慢转", { loop(0.7,$0) }),
            ("半圈折返", { loop(0.25,sin(6*$0)) }),
            ("绕别处", { loop(2,$0)*0.6+Point(1.5,0) }),
            ("离脸太远", { loop(1.8,$0)*2.8 }),
            ("经过车身", { wave(3.5,$0)-Point(0,2.1) }),
            ("反复离开视线", { $0.truncatingRemainder(dividingBy:0.35) < 0.22 ? wave(3.3,$0) : nil })
        ]
        for (name,path) in ordinary {
            let result = trace(9,fps,fps,path)
            precondition(result.peak < 0.5,"\(name) 误判 \(fps) \(result)")
        }
        let partial = trace(2,fps,fps) { loop(1.3,$0) }
        precondition(partial.peak > 0.8 && partial.peak < 1)
    }

    var gesture = ActShake()
    for i in 0...162 {
        let t = Double(i)/120
        gesture.sample(wave(3.3,t),at:base+t)
    }
    let peak = gesture.level(at:base+1.35)
    precondition(peak > 0.5 && peak < 1)
    var last = peak
    for i in 163...420 {
        let t = base+Double(i)/120
        gesture.sample(wave(3.3,1.35),at:t)
        let value = gesture.level(at:t)
        precondition(value <= last)
        last = value
    }
    precondition(last == 0)
    for i in 0...90 {
        let t = Double(i)/60
        gesture.sample(wave(3.5,t),at:base+4+t)
    }
    precondition(gesture.level(at:base+5.5) > 0.5)
    gesture.reset()
    precondition(gesture.level(at:base+5.5) == 0)
    print("普通轨迹无预兆，停手回落、按下清空通过")
}
