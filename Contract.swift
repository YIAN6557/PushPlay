// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit
import simd

// 系统、舞台和动作共用的接口。

enum StageMode { case hidden, entering, select, inserting, parking, corner, leaving }

struct TapeItem {
    enum Kind: String { case playlist, album }
    let id: String, kind: Kind, name: String, artist: String
    var cover: CGImage?
}

struct NowPlaying { var playing: Bool, title: String, artist: String }

// 车上屏幕或气泡里的一句话。action 是点下去要做的事，交给系统层处理
struct Notice { let text: String, button: String?, action: String? }

// 落页后报告实际可见的六格和仓位。手动刷新时也复核已有图。
struct CoverPage {
    let visible, missing: [String]
    let recheck: Bool

    init(visible: [String], missing: [String], recheck: Bool) {
        self.visible = visible; self.missing = missing; self.recheck = recheck
    }
    init(_ missing: [String]) {
        self.init(visible: missing, missing: missing, recheck: false)
    }
}

enum StageEvent {
    case ready, shown, hidden
    case selecting(Bool), covers(CoverPage)
    case play(TapeItem)
    case previous, next, playPause
    case menu(NSPoint)
    case fix(String?)
    case failed(String)
}

// 舞台：选带、镜头、窗口、鼠标键盘、新春版。系统层只通过这里跟画面说话，都在主线程
@MainActor
protocol StageControl: AnyObject {
    var mode: StageMode { get }
    var onEvent: (@MainActor (StageEvent) -> Void)? { get set }
    func summon()
    func dismiss()
    func quit(_ done: @escaping () -> Void)
    func setLibrary(_ items: [TapeItem], recheck: Bool)
    func setCover(_ image: CGImage?, for id: String)
    func musicClosed(_ pid: pid_t)
    func loading()
    func nowPlaying(_ state: NowPlaying)
    func ended()
    func notice(_ notice: Notice?)
    func receive(_ pulse: Pulse)
    func setFestival(_ on: Bool, switched: Bool)
    func setLowPower(_ on: Bool)
}

extension StageControl {
    func setLibrary(_ items: [TapeItem]) { setLibrary(items, recheck: false) }
    // 启动时本来就是新春版的不算切换，只有用户亲手切过去才放烟花。
    func setFestival(_ on: Bool) { setFestival(on, switched: false) }
}

// 表演：浣熊全身、推车位移、舱盖、抽屉、夹爪和选中的那一盘，手和物体要对上，所以归一处管
enum Cue {
    case enter, open, browse, hover(Int?), choose(Int), waitLoading, firstBeat, park, rest, nextSong, pause, resume
    case touched, reopen, leave
}

// 在旧画幅里计算视角。拖动只平移取景框，眼神和画面共用同一镜头。
struct StageLens {
    var browse: Float = 0, park: Float = 0, corner: Float = 0, size: Float = 1
    func eye(_ root: Matrix) -> Vec {
        let s = root.columns.0.x, k = (1-s)/(1-ActFlow.parkScale)
        let travel = root.columns.3.x - (browse+(park-browse)*k)
        let x = min(12,max(-12,travel*size+corner*k))
        return Vec(13-x,7.9,44)/s
    }
}

struct PerformanceInput {
    var lens = StageLens()
    var pulse = Pulse()
    var pointer: SIMD2<Float>?      // 模型坐标里的鼠标位置，离得远就是 nil
    var hour = 12, playing = false, lowPower = false
    var tapeInHand: Matrix?         // 舞台交过来的磁带起点
}

struct CarPose {
    var root = identity             // 整辆车和人一起移动、缩放
    var lid: Float = 0, drawer: Float = 0, wheels: Float = 0, claw = identity
    var chosenTape: Matrix?         // 表演接管时的磁带位置；nil 表示归舞台管
}

protocol Performer: AnyObject {
    var car: CarPose { get }
    var settled: Bool { get }       // 这一段演完了，舞台可以进下一个状态
    func cue(_ cue: Cue)
    func update(_ dt: Double, _ input: PerformanceInput)
}
