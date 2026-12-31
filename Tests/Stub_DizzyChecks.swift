// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit
import simd

@MainActor extension IntegratedChecks {
    static func checkDizzy() throws {
        typealias Point = SIMD2<Float>
        let center = Point(0.18,3.62)
        func send(_ stage: Stage, _ fps: Int, _ dt: Double, _ circle: Bool = false) {
            let tick = 1/Double(fps)
            for i in 1...(120/fps) {
                let stamp = dt+Double(i)/120
                let a = Float(stamp*Double.pi)*(circle ? -3 : 6)
                let p = center+Point(cos(a),circle ? sin(a) : 0)
                stage.look(p)
                stage.trackShake(p,at:stamp)
            }
            stage.advance(tick,now:dt+tick)
        }
        // 抱尾巴时尾巴会撑宽。先去掉缩放再取转角，否则会把变宽误量成转动。
        func turn(_ m: Matrix) -> Quat {
            func axis(_ v: SIMD4<Float>) -> Vec { Vec(v.x,v.y,v.z) }
            let x = simd_normalize(axis(m.columns.0)), z = simd_normalize(simd_cross(x,axis(m.columns.1)))
            return Quat(simd_float3x3(x,simd_cross(z,x),z))
        }
        func ride() throws -> Timeline {
            let t = try Timeline(), s = t.stage
            s.select(2)
            try t.reach(.wait)
            s.nowPlaying(NowPlaying(playing:true,title:"初夏",artist:""))
            try t.reach(.sit)
            t.advance(33)
            return t
        }
        for fps in [20,30,60] {
            let test = try ride(), stage = test.stage, m = stage.motion!
            let dt = 1.0/Double(fps)
            stage.setLowPower(fps == 20)
            stage.look(center)
            stage.hold(true)
            for i in 0..<3*fps { send(stage,fps,Double(i)*dt) }
            precondition(m.shakeLevel == 0 && m.dizzyTime == nil && m.watchingCursor)
            stage.hold(false)
            for i in 3*fps..<fps*9/2 { send(stage,fps,Double(i)*dt) }
            precondition(m.shakeLevel > 0.5 && m.dizzyTime == nil)
            for i in fps*9/2..<7*fps { stage.advance(dt,now:Double(i+1)*dt) }
            precondition(m.shakeLevel == 0 && m.dizzyTime == nil && m.seated)
            stage.nowPlaying(NowPlaying(playing:false,title:"初夏",artist:""))
            for i in 7*fps..<10*fps { send(stage,fps,Double(i)*dt) }
            precondition(m.shakeLevel == 0 && m.dizzyTime == nil)
            stage.nowPlaying(NowPlaying(playing:true,title:"初夏",artist:""))
            let spin = stage.spin
            var start = 0, end = 0, maxMove: Float = 0, maxTurn: Float = 0, worst = "", count = 0
            var last = m.joints, lowest: Float = 10, phases = Set<String>()
            for i in 10*fps..<31*fps {
                let t = Double(i)*dt
                let old = m.dizzyTime
                stage.receive(Pulse(beat:t*2,bpm:120,low:0.64,level:0.61,energy:0.52,live:true))
                send(stage,fps,t,fps == 30)
                if old == nil && m.dizzyTime != nil {
                    count += 1
                    if count == 2 {
                        precondition(i-end >= 9*fps && i-end < 11*fps)
                        break
                    }
                    start = i
                }
                if old != nil && m.dizzyTime == nil { end = i }
                if let t = m.dizzyTime {
                    precondition(stage.playing && m.pulse.live && stage.step == .sit && stage.loaded?.id == "pl-2")
                    precondition(!m.watchingCursor)
                    lowest = min(lowest,m.joints["hip"]!.columns.3.y)
                    phases.insert(m.action)
                    for key in ["head","hip","hand_L","hand_R","foot_L","foot_R","sway_tail_5","brim"] {
                        let a = last[key]!, b = m.joints[key]!
                        let speed = simd_distance(a.columns.3,b.columns.3)*Float(fps)
                        let d = 2*acos(min(1,abs(simd_dot(turn(a),turn(b)))))*Float(fps)
                        if speed > maxMove { maxMove = speed; worst = key+"@"+String(t) }
                        maxTurn = max(maxTurn,d)
                        precondition(speed.isFinite && d.isFinite,"关节无效")
                    }
                }
                if i > end+fps && end > 0 { precondition(m.watchingCursor) }
                last = m.joints
            }
            print("晃晕",fps,"帧，触发/落稳",Double(start)*dt-10,Double(end-start)*dt,"秒，最大移动/转速",maxMove,maxTurn,worst)
            precondition(count == 2 && abs(Double(end-start)*dt-6.97) < 0.065)
            precondition((0.28...0.33).contains(lowest) && spin-stage.spin > 30)
            precondition(phases.isSuperset(of:["眼冒金星","失去平衡","甩头","撑地起身","拍裤子","扶正帽子","拉衣摆","回望"]))
            precondition(maxMove < 22 && maxTurn < 38)
        }

        // 触发、跌落前后、整理、蓄力、腾空和回座，分别检查控制回调。
        let times = [0.23,1.28,1.62,2.02,2.51,3.27,4.78,5.91,6.41,6.85]
        for at in times {
            for op in 0..<6 {
                let test = try ride(), s = test.stage, m = s.motion!
                s.startDizzy()
                test.advance(Int(at*60))
                precondition(m.dizzyTime != nil)
                let p = actPoint(m.joints["hip"]!)
                switch op {
                case 0: s.summon()
                case 1: s.tap(.actor)
                case 2: s.ended()
                case 3: s.dismiss()
                case 4:
                    var replies = 0
                    s.quit { replies += 1 }
                    s.quit { replies += 1 }
                    var last = p
                    for _ in 0..<130 where m.dizzyTime != nil {
                        test.advance(1)
                        let hip = actPoint(m.joints["hip"]!)
                        precondition(simd_distance(last,hip) < 0.32,"退出时位移跳变")
                        last = hip
                    }
                    precondition(m.dizzyTime == nil)
                    try test.reach(.idle)
                    precondition(replies == 2 && s.motion == nil)
                    continue
                default:
                    let pose = m.joints, time = m.dizzyTime
                    s.hold(true)
                    s.arrange(StageLayout(CGRect(x:-1280,y:0,width:1280,height:720),2,position:CGPoint(x:0.1,y:0.96)))
                    s.resetShake()
                    s.hold(false)
                    precondition(m.joints == pose && m.dizzyTime == time)
                    s.setFestival(true)
                    s.nowPlaying(NowPlaying(playing:false,title:"初夏",artist:""))
                    test.advance(6)
                    precondition(!s.playing && s.step == .sit)
                    s.nowPlaying(NowPlaying(playing:true,title:"初夏",artist:""))
                    s.nowPlaying(NowPlaying(playing:true,title:"深秋",artist:""))
                    s.loading()
                    test.advance(6)
                    s.nowPlaying(NowPlaying(playing:true,title:"初冬",artist:""))
                    test.advance(440)
                    precondition(m.seated && s.step == .sit && m.dizzyTime == nil && s.festival && s.playing)
                    precondition(test.plays == ["pl-2"])
                    continue
                }
                var last = p
                let goal: Stage.Step = op == 3 ? .idle : .browse
                for _ in 0..<540 where s.step != goal {
                    let wasDizzy = m.dizzyTime != nil
                    test.advance(1)
                    let hip = actPoint(m.joints["hip"]!)
                    if wasDizzy { precondition(simd_distance(last,hip) < 0.32,"打断时位移跳变") }
                    last = hip
                }
                precondition(s.step == goal && test.plays == ["pl-2"] && m.dizzyTime == nil)
                precondition((s.loaded == nil) == (op == 2))
            }
        }
        print("晃晕 10 个时刻各测选带、点按、播完、收起、二次退出回调，以及拖动、暂停、切歌、重新载入、换装")
    }
}
