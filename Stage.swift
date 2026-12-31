// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit
import simd

// 主线程上只跑一条时间线。播放确认、补封面和换资料库可以随时回来。
final class Stage {
    enum Step { case idle, enter, open, browse, exchange, fold, deal, swap, insert, wait, beat, park, sit, reopen, eject, pack, leave }
    private(set) var mode = StageMode.hidden, step = Step.idle
    @MainActor var onEvent: (@MainActor (StageEvent) -> Void)? {
        didSet { if oldValue == nil { DispatchQueue.main.async { [weak self] in self?.onEvent?(.ready) } } }
    }
    let root: URL
    private(set) var motion: Motion!
    private(set) var window: StageWindow?
    private var program: Program?
    private(set) var finished: (() -> Void)?
    private(set) var age = 0.0
    private var speed = 1.0, greetingUntil = 0.0
    // 磁带摊开后满这么多秒没人理，就收好坐回角落。
    static let patience = 15.0
    private(set) var idle = 0.0
    private var resting = false
    private(set) var pendingHide = false, pendingOpen = false, pendingEnd = false
    private var items = [TapeItem](), received = false
    private struct Update {
        var rows: [TapeItem], covers = [String:CGImage]()
    }
    private var incoming: Update?, replacement: Update?
    var busy: Bool { incoming != nil || selection != nil || queued > 0 || holding || finished != nil }
    private var selecting = false, keyboardFocus = false
    private(set) var holding = false
    private var changing = [Int](), recheckArt = false
    private(set) var queued = 0
    private var swapping = false
    private struct Selection {
        let page: Int, id: String, pid: pid_t?
    }
    private var selection: Selection?
    private let musicPID: @MainActor () -> pid_t?
    private var song = "", input = PerformanceInput()
    private(set) var hoverZoom: Float = 1.054
    private(set) var lifted = [Float](repeating:0,count:6)
    private(set) var page = 0, hover: Int?, choice: Int?, loaded: TapeItem?
    private(set) var shelf = [TapeItem?](repeating:nil,count:6)
    private(set) var positions = StageTape.closed
    private(set) var deck = StageTape.inserted, drawer: Float = 0, flap: Float = 0
    private(set) var time = 0.0, spin: Float = 0, fan: Float = 0, flash = 0
    private(set) var playing = false, loadingSong = false, festival = false, saving = false
    private(set) var message: Notice?, buttonTime = [Double](repeating:-1,count:3)
    private(set) var lastSlot = -1, festivalCue = Step.idle
    private var lastMinute = -1
    private var shake = ActShake(), sampling = false, coolUntil = 0.0
    // 烟花这一场。切换时记下，等到能演的时候演一次。
    var fireworkDue: FireworkDue?, fireworkSeed: UInt64?
    var show: Firework?, showTime: Float = 0, showStop: Float?
    var fireworkBox: FireworkBox?
    private(set) var layout: StageLayout?
    private var pages: Int { max(1,(items.count+5)/6) }
    var choosing: Bool { step == .browse || step == .deal || step == .fold || step == .exchange }
    var activeBay: Int { choosing ? (hover ?? -1) : lastSlot }
    var note: Notice? { step == .browse || step == .exchange || step == .sit || step == .wait ? message : nil }
    var fps: Int { step == .sit && show == nil && motion?.fireworkTime == nil ? (saving ? 20 : 30) : (saving ? 30 : 60) }
    var display: Car.Panel {
        if festival && (step == .enter || step == .open && age < 0.08 || time < greetingUntil) { return .greeting(L("greeting")) }
        switch step {
        case .enter, .leave: return .clock
        case .park, .beat, .wait, .sit:
            if loadingSong { return .text(L("loading")) }
            return song.isEmpty ? .clock : .song(song)
        default:
            if items.isEmpty { return .text(L(received ? "emptyShelf" : "reading")) }
            return .text("\(page+1)/\(pages)")
        }
    }

    init(root: URL, musicPID: @escaping @MainActor () -> pid_t? = {
        NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.Music").first?.processIdentifier
    }) {
        self.root = root
        self.musicPID = musicPID
    }
    func available(_ i: Int) -> Bool {
        shelf.indices.contains(i) && shelf[i] != nil && shelf[i]?.id != loaded?.id
    }
}

extension Stage: StageControl {}

// 绘制层同步读上面的姿态。所有状态变更、窗口操作和事件回调在主执行器。
@MainActor extension Stage {
    func summon() {
        guard finished == nil else { return }
        switch step {
        case .idle:
            do {
                if program == nil { program = try Program(root) }
                let host = StageWindow(self)
                window = host
                try host.show(program!)
            } catch { fail(error) }
        case .sit: window?.requestKeys(); reopen()
        case .browse, .exchange:
            if loaded != nil { pack() } else { dismiss() }
        case .pack, .leave, .swap, .insert, .park, .wait, .beat:
            window?.requestKeys(); pendingOpen = true; speed = 5
        default: speed = 5
        }
    }
    func arrange(_ layout: StageLayout) {
        // 拖走或换屏以后，留白和原来量的不一样了。
        if self.layout != nil { stopFirework() }
        self.layout = layout
        layout.place(motion)
        input.lens = layout.lens
        hoverZoom = layout.hoverZoom
    }
    func begin(_ actor: Motion, half: Float, layout: StageLayout? = nil) {
        motion = actor
        actor.halfWidth = half
        pendingHide = false; pendingOpen = false; resting = false
        time = 0; coolUntil = 0; resetShake(); greetingUntil = 0; lastMinute = -1
        positions = StageTape.closed; deck = StageTape.inserted; drawer = 0; flap = 0
        buttonTime = [-1,-1,-1]
        input = PerformanceInput()
        if let layout { arrange(layout) }
        mode = .entering; festivalCue = .enter
        start(.enter,.enter)
        onEvent?(.shown)
        setSelecting(true)
    }
    func dismiss() {
        guard mode != .hidden else { return }
        pendingOpen = false; pendingHide = true
        if choice == nil { selection = nil }
        setSelecting(false)
        window?.keys(false)
        if window?.suspended == true { hide(); return }
        if step == .browse { pack() }
        else if step == .sit || step == .wait || step == .beat { leave() }
        else { speed = 5 }
    }
    func quit(_ done: @escaping () -> Void) {
        if mode == .hidden { done(); return }
        let prior = finished
        finished = { prior?(); done() }
        dismiss()
        // 在空中先接完落地动作，避免退出加速跨过整段下落。
        speed = motion?.dizzyTime == nil ? 12 : 1
        // 切换空间或合盖时，帧钟可能已停。
        DispatchQueue.main.asyncAfter(deadline:.now()+0.75) { [weak self] in
            if let self, self.finished != nil { self.hide() }
        }
    }
    func fail(_ error: Error) {
        onEvent?(.failed(String(describing:error)))
        hide()
    }
    private func hide() {
        let again = pendingOpen && finished == nil
        setSelecting(false)
        clearFirework(); layout = nil
        mode = .hidden; step = .idle; motion = nil
        window?.close(); window = nil
        hover = nil; choice = nil; speed = 1; queued = 0; selection = nil
        lifted = [Float](repeating:0,count:6)
        pendingHide = false; pendingOpen = false
        if pendingEnd { unload() }
        if let latest = incoming ?? replacement { items = latest.rows }
        incoming = nil; replacement = nil; changing = []
        holding = false; keyboardFocus = false
        loaded?.cover = nil
        shelf = [TapeItem?](repeating:nil,count:6)
        input = PerformanceInput()
        onEvent?(.hidden)
        let done = finished; finished = nil
        done?()
        if again { summon() }
    }

    // 一次叫出只触发一次重读。翻页、退带和局部换带不重启计时。
    private func setSelecting(_ active: Bool) {
        guard active != selecting else { return }
        selecting = active
        onEvent?(.selecting(active))
        if active {
            let latest = incoming
            incoming = nil
            refresh(latest)
        }
    }

    func setLibrary(_ list: [TapeItem], recheck: Bool) {
        received = true
        // 回车排队期间换库，须重新确认。已经抓起的磁带继续按原编号装盘。
        if choice == nil { selection = nil }
        if recheck { recheckArt = true }
        // 离屏样片可随名单附图。仅接收时分开六张，翻页和收起都不再改整份名单。
        var prepared = Update(rows:list)
        let start = min(page,max(0,(list.count-1)/6))*6
        for i in list.indices where list[i].cover != nil {
            if (start..<start+6).contains(i) { prepared.covers[list[i].id] = list[i].cover }
            prepared.rows[i].cover = nil
        }
        // 磁带还在仓内时可直接装好。其余时刻只保留最新一次更新。
        if step == .idle || step == .sit || step == .enter || step == .reopen || step == .open && age <= 0.54 {
            incoming = nil
            refresh(prepared)
        } else { incoming = prepared }
    }

    // 用户碰了车、浣熊或磁带，重新数秒。
    func touch() { idle = 0 }
    func hold(_ down: Bool) {
        touch()
        holding = down
        if down { resetShake() }
    }

    private var canShake: Bool {
        step == .sit && playing && !holding && !pendingHide && !pendingOpen && !pendingEnd &&
            time >= coolUntil && motion.seated && motion.dizzyTime == nil && motion.fireworkTime == nil && show == nil
    }
    func trackShake(_ pointer: SIMD2<Float>?, at stamp: Double) {
        guard canShake else { return }
        let pointer = motion.watchingCursor ? pointer : nil
        if pointer == nil && !sampling { return }
        let p = motion.profile
        sampling = true
        shake.sample(pointer.map { $0-SIMD2(p.seat.x,p.sightHeight.y) },at:stamp)
    }
    func resetShake() {
        shake.reset()
        sampling = false
        motion?.shakeLevel = 0
    }
    func startDizzy() {
        guard canShake else { return }
        resetShake()
        motion.startDizzy()
    }

    private func exchangeIfReady() {
        guard let next = incoming, !holding, !pendingHide, window?.overTape != true,
              hover == nil || keyboardFocus else { return }
        let offset = min(page,max(0,(next.rows.count-1)/6))*6
        let slots = shelf.indices.filter { i in
            let a = shelf[i], b = offset+i < next.rows.count ? next.rows[offset+i] : nil
            return a?.id != b?.id || a?.kind != b?.kind || a?.name != b?.name || a?.artist != b?.artist
        }
        if slots.isEmpty {
            incoming = nil
            refresh(next)
            return
        }
        if let hover, slots.contains(hover) { point(nil) }
        // 等上一盘放大或缩回的动作完成，避免它停在邻盘正前方。
        guard lifted.indices.allSatisfy({ $0 == hover ? lifted[$0] > 0.99 : lifted[$0] < 0.01 }) else { return }
        changing = slots; replacement = next; incoming = nil
        start(.exchange)
    }

    // 图片跟着编号走。沿用原图对象，未动的标签和带壳便不必重画。
    private func refresh(_ update: Update? = nil) {
        if let update { items = update.rows }
        page = min(page,pages-1)
        let offset = page*6
        let old = (shelf + [loaded]).compactMap { $0 }
        for i in 0..<6 {
            let j = offset+i
            guard j < items.count else { shelf[i] = nil; continue }
            var item = items[j]
            item.cover = old.first { $0.id == item.id && $0.cover != nil }?.cover
                ?? update?.covers[item.id].map(TapeLabel.thumbnail)
            shelf[i] = item
        }
        if let i = hover, !available(i) { point(nil) }
        guard selecting else { return }
        var visible = shelf.compactMap { $0 }
        if let loaded, !visible.contains(where: { $0.id == loaded.id }) { visible.append(loaded) }
        let recheck = recheckArt && incoming == nil && replacement == nil
        if recheck { recheckArt = false }
        onEvent?(.covers(CoverPage(visible:visible.map(\.id),
                                   missing:visible.compactMap { $0.cover == nil ? $0.id : nil },recheck:recheck)))
    }
    func setCover(_ image: CGImage?, for id: String) {
        guard mode != .hidden else { return }
        let index = shelf.firstIndex { $0?.id == id }
        guard index != nil || loaded?.id == id else { return }
        let thumbnail = image.map(TapeLabel.thumbnail)
        if let index { shelf[index]?.cover = thumbnail }
        if loaded?.id == id { loaded?.cover = thumbnail }
    }
    func musicClosed(_ pid: pid_t) {
        if selection?.pid == pid { selection = nil }
    }
    func loading() {
        resetShake()
        loadingSong = true
        if playing { playing = false; motion?.cue(.pause) }
    }
    func nowPlaying(_ state: NowPlaying) {
        let wasPlaying = playing, waiting = loadingSong
        loadingSong = false
        playing = state.playing
        if !playing { resetShake() }
        if playing { pendingEnd = false }
        let title = state.artist.isEmpty ? state.title : state.title+" — "+state.artist
        let next = !title.isEmpty && title != song
        if !title.isEmpty { song = title }
        guard let motion, loaded != nil else { return }
        let standing = step == .sit && motion.dizzyTime == nil && motion.fireworkTime == nil && !motion.seated
        if playing && (step == .wait || waiting && step == .park || standing && !wasPlaying) {
            if step == .wait { start(.beat,.firstBeat) }
            else { motion.cue(.firstBeat); if step == .sit { start(.park) } }
        } else if playing != wasPlaying {
            motion.cue(playing ? .resume : .pause)
        } else if next && playing { motion.cue(.nextSong); flash += 1 }
    }
    func ended() {
        playing = false; loadingSong = false; song = ""
        guard loaded != nil else { return }
        pendingEnd = true
        switch step {
        case .idle: unload()
        case .sit: reopen()
        case .browse: point(nil); start(.eject)
        case .wait, .beat: reopen()
        default: break
        }
    }
    private func unload() {
        loaded = nil; pendingEnd = false; lastSlot = -1
        deck = StageTape.inserted
    }
    func notice(_ notice: Notice?) { message = notice }
    func receive(_ pulse: Pulse) {
        guard motion != nil, pulse.bars.count == 24 else { return }
        motion.receive(pulse)
    }
    func setFestival(_ on: Bool, switched: Bool) {
        guard festival != on else { return }
        festival = on
        touch()
        greetingUntil = 0
        if on && mode == .select { greet() }
        else if mode == .inserting { festivalCue = .park }
        // 换回日常版立刻收掉。藏着时切过去的，记到下次坐好。
        if on && switched { fireworkDue = mode == .hidden ? .seat : .any }
        else if !on { fireworkDue = nil; stopFirework() }
    }
    func setLowPower(_ on: Bool) { saving = on }
    func look(_ pointer: SIMD2<Float>?) { input.pointer = pointer }
    func point(_ i: Int?, keyboard: Bool = false) {
        let valid = step == .browse ? i.flatMap { available($0) ? $0 : nil } : nil
        keyboardFocus = keyboard && valid != nil
        guard valid != hover else { return }
        hover = valid
        motion?.cue(.hover(valid))
    }
    func tap(_ hit: StageHit) {
        touch()
        resetShake()
        if case .button(let i) = hit { press(i); return }
        if hit == .notice { onEvent?(.fix(note?.action)); return }
        if step == .exchange, case .tape(let i) = hit {
            if available(i), !changing.contains(i), let item = shelf[i], queued == 0, !pendingHide {
                selection = Selection(page:page,id:item.id,pid:musicPID())
                speed = 5
            }
            return
        }
        if step != .browse && step != .sit {
            if step != .idle { speed = max(speed,5) }
            return
        }
        switch hit {
        case .tape(let i): select(i)
        case .actor:
            if choosing { window?.requestKeys(); window?.keys(true) }
            motion?.cue(.touched)
            if mode == .corner { summon() }
        case .car: summon()
        default: break
        }
    }
    func key(_ code: UInt16, repeat held: Bool = false) -> Bool {
        touch()
        switch code {
        case 53: dismiss()
        case 123,124: turn(code == 124 ? 1 : -1)
        case 36,76: if !held { enterKey() }
        default: return false
        }
        return true
    }
    func press(_ i: Int) {
        guard (0...2).contains(i), finished == nil else { return }
        buttonTime[i] = time
        onEvent?([StageEvent.previous,.playPause,.next][i])
    }
    func turn(_ delta: Int) {
        touch()
        guard choosing, pages > 1, !pendingHide else { return }
        selection = nil
        queued = (queued+delta%pages)%pages
        if step == .browse { point(nil); start(.fold) }
        else { speed = 3 }
    }
    func enterKey() {
        guard choosing, !pendingHide else { return }
        if step == .exchange && queued == 0 {
            if let i = hover ?? shelf.indices.first(where:available) { tap(.tape(i)) }
            return
        }
        if step != .browse {
            // 排队只认按键当时目标页的可选盘，绝不转去执行气泡动作。
            guard incoming == nil else { return }
            let list = replacement?.rows ?? items
            let count = max(1,(list.count+5)/6)
            let target = (min(page,count-1)+queued%count+count)%count
            let offset = target*6
            let item = list[offset..<min(offset+6,list.count)].first { $0.id != loaded?.id }
            selection = item.map { Selection(page:target,id:$0.id,pid:musicPID()) }
            return
        }
        if let i = hover ?? shelf.indices.first(where:available) { select(i) }
        else if let note { onEvent?(.fix(note.action)) }
        else if loaded != nil { pack() }
        else { onEvent?(.fix(nil)) }
    }
    func select(_ i: Int) {
        guard step == .browse, available(i), !pendingHide, let item = shelf[i] else { return }
        selection = Selection(page:page,id:item.id,pid:musicPID())
        confirmSelection()
    }
    private func confirmSelection() {
        guard let request = selection, request.page == page, !pendingHide,
              let i = shelf.firstIndex(where:{ $0?.id == request.id }), available(i)
        else { selection = nil; return }
        // 选带优先。浣熊先跑回车把，回来再接这一盘。
        if motion.fireworkTime != nil { stopFirework(); speed = max(speed,2); return }
        window?.keys(false)
        choice = i
        point(nil)
        greetingUntil = 0
        mode = .inserting
        setSelecting(false)
        swapping = loaded != nil
        if swapping { start(.swap) }
        else { insert() }
    }
    private func insert() {
        guard let choice else { return }
        lastSlot = choice
        input.tapeInHand = motion.body * positions[choice]
        lifted[choice] = 0
        start(.insert,.choose(choice))
    }
    private func start(_ step: Step, _ cue: Cue? = nil) {
        if step != self.step {
            if motion.fireworkTime == nil { clearFirework() }
            if self.step == .sit { resetShake() }
            window?.endDrag()
        }
        self.step = step; age = 0
        if let cue { motion.cue(cue) }
    }
    private func greet() {
        greetingUntil = festival ? time+2.1 : 0
        festivalCue = .open
    }
    private func browse() {
        mode = .select; lastSlot = -1
        touch()
        lifted = [Float](repeating:0,count:6)
        positions = StageTape.open
        if pendingEnd { start(.eject); return }
        if pendingHide { pack(); return }
        if queued != 0 { start(.fold); return }
        speed = 1
        start(.browse,.browse)
        window?.keys(true)
        confirmSelection()
    }
    private func park() {
        mode = .parking; festivalCue = .park
        start(.park,resting ? .rest : .park)
        resting = false
    }
    // 按着、开着菜单、正在演或还在读资料库，都不算没人理。
    private func waitForChoice(_ dt: Double) {
        guard !holding, selection == nil, !fireworkActive, received || message != nil else { touch(); return }
        idle += dt
        guard idle >= Self.patience else { return }
        resting = true
        pack()
    }
    private func reopen() {
        if motion.fireworkTime != nil {
            if !pendingEnd { pendingOpen = true }
            stopFirework()
            return
        }
        if motion.dizzyTime != nil {
            if !pendingEnd { pendingOpen = true }
            motion.interruptDizzy()
            return
        }
        mode = .entering; festivalCue = .reopen; pendingOpen = false
        start(.reopen,.reopen)
        setSelecting(true)
    }
    private func pack() {
        window?.keys(false)
        setSelecting(false)
        queued = 0; selection = nil
        stopFirework()
        if step == .exchange { speed = 5; return }
        point(nil)
        start(.pack)
    }
    private func leave() {
        if motion.fireworkTime != nil { stopFirework(); return }
        if motion.dizzyTime != nil { motion.interruptDizzy(); return }
        mode = .leaving; festivalCue = .leave; greetingUntil = 0
        start(.leave,.leave)
    }

    private func lift(_ m: Matrix, _ i: Int) -> Matrix {
        let h = lifted[i], s = 1+h*(hoverZoom-1)
        return m * .move(0,h*0.285,h*0.39) * .scale(s,s,s)
    }

    private func fly(_ k: Float, _ tick: Double, back: Bool = false) {
        let phase = min(1,max(0,k)), decay = k <= 0 ? 0 : exp(-16*Float(tick))
        for i in shelf.indices where i != choice {
            lifted[i] *= decay
            positions[i] = lift(StageTape.spread(i,phase,returning:back),i)
        }
    }

    private func exchange(_ t: Float) {
        for i in changing { positions[i] = StageTape.exchange(i,t) }
        if t >= StageTape.returned, let replacement {
            self.replacement = nil
            refresh(replacement)
        }
        guard t >= StageTape.replaced else { return }
        changing = []
        start(.browse)
        if !selecting { pack(); return }
        speed = 1
        if pendingEnd || queued != 0 { point(nil); browse() }
        else { confirmSelection() }
    }

    private func eject(_ t: Float) {
        let slot = shelf.firstIndex { $0?.id == loaded?.id }
        (deck,drawer,flap) = StageTape.eject(t,to:slot,display:step == .swap || mode == .select)
        if step == .swap && t >= 0.42 { drawer = 1; flap = 1 }
        guard t >= 0.68 else { return }
        unload()
        if step == .swap { insert() }
        else if mode == .select { browse() }
        else { start(.deal) }
    }

    func advance(_ dt: Double, now: Double? = nil) {
        guard let motion else { return }
        let tick = dt*speed
        let before = age
        age += tick; time += dt
        if Int(time/60) != lastMinute {
            input.hour = Calendar.current.component(.hour,from:Date())
            lastMinute = Int(time/60)
        }
        input.playing = playing; input.lowPower = saving
        motion.visibleSlots = shelf.indices.reduce(UInt8(0)) { available($1) ? $0 | (1 << $1) : $0 }
        if sampling {
            if canShake {
                motion.shakeLevel = shake.level(at:now ?? time)
                if motion.shakeLevel >= 1 && motion.watchingCursor { startDizzy() }
            } else { resetShake() }
        }
        if fireworkDue != nil { tryFirework() }
        let performing = motion.dizzyTime != nil
        motion.update(tick,input)
        if show != nil { advanceFirework(tick) }
        if performing && motion.dizzyTime == nil {
            coolUntil = time+8
            if finished != nil { speed = 12 }
        }
        let pose = motion.car
        drawer = pose.drawer; flap = motion.flap
        fan -= Float(dt)*(playing ? 8 : 2)
        if playing { spin -= Float(dt)*2.6 }
        let t = Float(age)
        switch step {
        case .enter:
            if motion.settled {
                if pendingHide { leave(); return }
                start(.open,.open)
            }
        case .open:
            if before < 0.08 && age >= 0.08 { greet() }
            fly((t-0.54)/0.84,tick)
            if age >= 1.38-1e-6 && motion.settled { browse() }
        case .browse:
            let blend = 1-exp(-16*Float(tick))
            for i in shelf.indices {
                let goal: Float = hover == i ? 1 : 0
                lifted[i] += (goal-lifted[i])*blend
                positions[i] = lift(StageTape.open[i],i)
            }
            if selection != nil && motion.fireworkTime == nil { speed = 1; confirmSelection() }
            if step == .browse { exchangeIfReady() }
            if step == .browse { waitForChoice(dt) }
        case .exchange: exchange(t)
        case .fold, .pack:
            let duration: Float = 0.58
            fly(1-t/duration,tick,back:true)
            if t >= duration {
                if step == .pack && motion.fireworkTime != nil { return }
                if pendingHide { leave() }
                else if step == .pack { park() }
                else {
                    page = (page+queued%pages+pages)%pages
                    queued = 0; refresh(); start(.deal)
                }
            }
        case .deal:
            let duration: Float = mode == .select ? 0.84 : 0.41
            fly(t/duration,tick)
            if t >= duration { browse(); if step == .browse { point(shelf.indices.first(where:available),keyboard:true) } }
        case .swap, .eject: eject(t)
        case .insert:
            // 直接换盘时，抽屉保持伸出，等夹爪接到下一盘再交给动作层。
            if swapping && t < 0.62 { drawer = 1; flap = 1 }
            fly(1-t/0.58,tick,back:true)
            if let i = choice, let tape = pose.chosenTape { positions[i] = motion.body.inverse * tape }
            if before < 1.47 && age >= 1.47 { flash += 1 }
            if motion.settled, let i = choice, let item = shelf[i] {
                finishInsert(item)
            }
        case .wait, .beat:
            if pendingHide { leave() }
            else if pendingOpen || pendingEnd { reopen() }
            else if step == .wait ? age >= 0.6 : motion.settled { park() }
        case .park:
            if pendingHide { leave() }
            else if pendingOpen || pendingEnd { reopen() }
            else if motion.settled {
                speed = 1; mode = .corner; festivalCue = playing ? .sit : .park
                start(.sit)
                if let incoming { self.incoming = nil; refresh(incoming) }
            }
        case .reopen:
            if motion.settled {
                if pendingHide { leave() }
                else if pendingEnd { start(.eject) }
                else { start(.deal) }
            }
        case .leave: if motion.settled { hide() }
        case .sit:
            // 火花收干净再换场，窗口只变一次。
            if motion.dizzyTime == nil && motion.fireworkTime == nil && fireworkSample == nil {
                if pendingHide { leave() }
                else if pendingOpen || pendingEnd { reopen() }
            }
        case .idle: break
        }
    }

    private func finishInsert(_ item: TapeItem) {
        choice = nil; input.tapeInHand = nil; positions = StageTape.closed
        if finished != nil { leave(); return }
        deck = StageTape.inserted; loaded = item; playing = false
        // 退出通知也可能还在路上。原进程消失时等机械臂放稳再退带。
        guard let request = selection, request.id == item.id,
              request.pid == nil || request.pid == musicPID() else {
            selection = nil
            pendingEnd = true; loadingSong = false; song = ""
            if pendingHide { leave() } else { reopen() }
            return
        }
        selection = nil; pendingEnd = false; loadingSong = true; song = item.name
        start(.wait,.waitLoading)
        onEvent?(.play(item))
    }
}
