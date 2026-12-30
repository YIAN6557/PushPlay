// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import simd
import Foundation

// 磁带在车身内的坐标。绕 x 放平后正面朝上。
enum StageTape {
    static let rack = ActTransfer.rack, deck = ActTransfer.deck, travel = ActTransfer.travel

    static func ease(_ t: Float, _ a: Float = 0, _ b: Float = 1) -> Float {
        let k = max(0,min(1,(t-a)/(b-a)))
        return k*k*(3-2*k)
    }
    static func show(_ i: Int) -> Vec { ActTransfer.show(i) }
    static func pose(_ p: Vec, _ rx: Float, _ rz: Float, _ scale: Float) -> Matrix {
        .move(p.x,p.y,p.z) * .rotate(rx,Vec(1,0,0)) * .rotate(rz) * .scale(scale,scale,scale)
    }

    // 先越过导轨，两排拉开距离后再转正。
    static func spread(_ i: Int, _ k: Float, returning: Bool = false, depthStart: Float = 0.61) -> Matrix {
        ActTransfer.flight(i,k,returning:returning,depthStart:depthStart)
    }
    static let closed = (0..<6).map { spread($0,0) }
    static let open = (0..<6).map { spread($0,1) }
    static let inserted = pose(deck,-Float.pi/2,0,1)

    // 只让内容有变的槽位沿原路回仓。贴纸在仓内换好，再升到原位。
    static let returned: Float = 0.28, replaced: Float = 0.68
    static func exchange(_ i: Int, _ t: Float) -> Matrix {
        // 靠近观众前先横移到位，避开没有回仓的邻盘。
        let k = t < returned ? 1-t/returned : min(1,(t-returned)/(replaced-returned))
        return spread(i,k,returning:t < returned,depthStart:0.72)
    }

    // 翻板先开，抽屉出来后整盘升到车顶上方再回架。
    static func eject(_ t: Float, to slot: Int?, display: Bool) -> (Matrix,Float,Float) {
        let drawer = ease(t,0.11,0.27)-ease(t,0.42,0.58)
        let flap = ease(t,0,0.11)-ease(t,0.58,0.68)
        let k = ease(t,0.42,0.66), i = slot ?? 0
        var p = deck + Vec(0,(2.28-deck.y)*ease(t,0.27,0.42),travel*ease(t,0.11,0.27))
        let raised = display && slot != nil
        let end = raised ? show(i) : rack[i]
        p += (end-p)*k
        p.y += 0.63*sin(k*Float.pi)
        let rz = raised ? -(Float(i)-2.5)*0.012 : -Float.pi/2
        return (pose(p,-Float.pi/2*(1-k),rz*k,actMix(1,raised ? ActTransfer.showScale : ActTransfer.rackScale,k)),drawer,flap)
    }
}
