// Copyright © 2026 @EianLu. All rights reserved. See LICENSE.md.
import AppKit
import QuartzCore

private final class StagePanel: NSPanel {
    weak var host: StageWindow?
    var takesKeys = false
    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        if let host, host.handle(event) { return }
        super.sendEvent(event)
    }
}

@MainActor final class StageWindow: NSObject {
    private weak var stage: Stage?
    private var panel: StagePanel?
    private let layer = CAMetalLayer()
    private var clock: DispatchSourceTimer?, lastTick = 0.0, rate = 0, checkAt = 0.0
    private var pauses = Set<String>(), screenID: String?
    private var position: CGPoint?
    private struct Drag {
        let hit: StageHit, start, offset: NSPoint
        var moved = false
    }
    private var drag: Drag?
    private var monitor: Any?, pointer: Any?, lastPoint: NSPoint?, mouseTime = -10.0
    private var wheel = CGFloat.zero, wheelTime = 0.0
    private var program: Program!, layout: StageLayout!
    private var alert: CATextLayer?, previousMessage = ""
    private var wantsKeys = true, keyboard = false
    private(set) var overTape = false
    private var sparks: FireworkPass?, sparkTask: Task<Void,Never>?
    private(set) var renderer: Renderer?
    private(set) var frames = 0
    var suspended: Bool { !pauses.isEmpty || panel?.occlusionState.contains(.visible) != true }
    init(_ stage: Stage) {
        self.stage = stage
        if let saved = UserDefaults.standard.dictionary(forKey:"stagePlacement"),
           let id = saved["screen"] as? String,
           let x = saved["x"] as? Double, let y = saved["y"] as? Double,
           (0...1).contains(x), (0...1).contains(y) {
            position = CGPoint(x:x,y:y)
            screenID = id
        }
    }

    private func reflow(dragTo point: NSPoint? = nil) {
        let mouse = point ?? NSEvent.mouseLocation
        let screens = NSScreen.screens.filter { $0.visibleFrame.width > 64 && $0.visibleFrame.height > 64 }
        func id(_ screen: NSScreen) -> String? {
            guard let n = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(n.uint32Value)?.takeRetainedValue() else { return nil }
            return CFUUIDCreateString(nil,uuid) as String
        }
        let under = screens.first { $0.frame.contains(mouse) }
        guard let screen = (point == nil ? nil : under) ??
                screens.first(where:{ id($0) == screenID }) ?? under ?? screens.first else { return }
        let area = screen.frame.intersection(screen.visibleFrame)
        let scale = screen.backingScaleFactor
        screenID = id(screen)
        if let point, let drag {
            // 抓点按模型单位换算，跨不同分辨率的屏幕时仍抓着同一处。
            let unit = layout.area == area ? layout.ppu : StageLayout(area,scale).ppu
            let x = (point.x-area.minX-drag.offset.x*unit).rounded()
            let y = (point.y-area.minY-drag.offset.y*unit).rounded()
            position = CGPoint(x:min(1,max(0,x/area.width)),y:min(1,max(0,y/area.height)))
        } else if let layout, layout.area == area, layout.scale == scale { return }
        layout = StageLayout(area,scale,position:position)
        if let stage, stage.motion != nil { stage.arrange(layout) }
    }
    func endDrag() {
        guard let drag else { return }
        self.drag = nil
        stage?.hold(false)
        if drag.moved, let position, let screenID {
            UserDefaults.standard.set(["screen":screenID,"x":position.x,"y":position.y],forKey:"stagePlacement")
        }
    }
    func show(_ program: Program) throws {
        guard let stage else { return }
        self.program = program
        reflow()
        guard let layout else { throw Failure("没有可用屏幕") }
        let actor = try Motion(directory:stage.root.appendingPathComponent("Data"))
        stage.begin(actor,half:layout.half,layout:layout)
        stage.advance(0)
        let frame = layout.frame(stage)
        let p = StagePanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        p.host = self; p.isOpaque = false; p.hasShadow = false; p.backgroundColor = .clear
        p.ignoresMouseEvents = true; p.acceptsMouseMovedEvents = true
        p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces,.canJoinAllApplications,.fullScreenAuxiliary,.stationary,.ignoresCycle]
        layer.device = program.device
        layer.maximumDrawableCount = 2
        layer.framebufferOnly = false
        layer.pixelFormat = .bgra8Unorm
        layer.isOpaque = false
        layer.colorspace = CGColorSpace(name:CGColorSpace.sRGB)
        let canvas = NSView(frame:NSRect(origin:.zero,size:frame.size))
        canvas.layer = layer; canvas.wantsLayer = true
        p.contentView = canvas
        panel = p
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
            center.addObserver(self,selector:#selector(state),name:name,object:nil)
        }
        for name in ["com.apple.screenIsLocked","com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().addObserver(self,selector:#selector(state),name:.init(name),object:nil)
        }
        let nc = NotificationCenter.default
        nc.addObserver(self,selector:#selector(state),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        nc.addObserver(self,selector:#selector(state),name:NSWindow.didChangeOcclusionStateNotification,object:p)
        nc.addObserver(self,selector:#selector(state),name:NSWindow.didChangeBackingPropertiesNotification,object:p)
        monitor = NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.otherMouseDown]) { [weak self] _ in
            self?.stage?.resetShake()
            self?.keys(false)
        }
        pointer = NSEvent.addGlobalMonitorForEvents(matching:.mouseMoved) { [weak self] event in self?.track(event) }
        p.orderFrontRegardless()
        resume()
    }

    func close() {
        sparkTask?.cancel()
        sparkTask = nil; sparks = nil
        stage?.resetShake()
        endDrag()
        stop()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if let pointer { NSEvent.removeMonitor(pointer); self.pointer = nil }
        panel?.orderOut(nil)
        renderer?.finish()
        renderer = nil
        // 清掉已呈现的交换缓冲，快速连开时不把大画布留给下一轮。
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.drawableSize = CGSize(width:1,height:1)
        layer.device = nil
        layer.contents = nil
        panel?.contentView?.layer = nil
        panel?.contentView = nil
        panel?.close(); panel = nil
        CATransaction.commit()
        DispatchQueue.main.async {
            CATransaction.flush()
            malloc_zone_pressure_relief(nil,0)
        }
    }
    @objc func state(_ note: Notification) {
        switch note.name {
        case NSWorkspace.screensDidSleepNotification: pauses.insert("屏幕")
        case NSWorkspace.screensDidWakeNotification: pauses.remove("屏幕")
        case NSWorkspace.willSleepNotification: pauses.insert("睡眠")
        case NSWorkspace.didWakeNotification: pauses.remove("睡眠")
        case NSWorkspace.sessionDidResignActiveNotification: pauses.insert("会话")
        case NSWorkspace.sessionDidBecomeActiveNotification: pauses.remove("会话")
        case .init("com.apple.screenIsLocked"): pauses.insert("锁屏")
        case .init("com.apple.screenIsUnlocked"): pauses.remove("锁屏")
        default: break
        }
        if !pauses.isEmpty { endDrag(); keys(false); panel?.ignoresMouseEvents = true }
        if note.name == NSApplication.didChangeScreenParametersNotification { stage?.resetShake(); endDrag() }
        if note.name != NSWindow.didChangeOcclusionStateNotification { reflow() }
        // 拔屏后窗口若在屏外，帧钟会先停，不能等下一帧才移回来。
        if let panel, let stage, stage.motion != nil, !panel.frame.intersects(layout.area) {
            panel.setFrame(layout.frame(stage),display:false)
        }
        resume()
    }
    private func stop() { clock?.cancel(); clock = nil }
    private func resume() {
        guard let stage, panel != nil, !suspended else { stage?.resetShake(); stop(); return }
        if clock != nil && rate == stage.fps { return }
        stop()
        rate = stage.fps
        lastTick = CACurrentMediaTime()
        let timer = DispatchSource.makeTimerSource(flags:.strict,queue:.main)
        timer.schedule(deadline:.now(),repeating:.nanoseconds(1_000_000_000/rate),leeway:.microseconds(300))
        timer.setEventHandler { [weak self] in autoreleasepool { self?.tick() } }
        clock = timer
        timer.resume()
    }
    // 烟花的着色器在它下车时就备好，点着的那一帧不卡。演完连同缓冲一起放掉。
    private func light(_ stage: Stage, _ renderer: Renderer) {
        guard stage.show != nil else {
            sparkTask?.cancel()
            sparkTask = nil; sparks = nil
            if renderer.firework != nil { renderer.firework = nil }
            return
        }
        if sparks == nil && sparkTask == nil {
            let device = program.device, root = stage.root
            sparkTask = Task { [weak self] in
                let pass = try? await FireworkPass.prepare(device,root)
                guard !Task.isCancelled, let self else { return }
                self.sparks = pass
                self.sparkTask = nil
            }
        }
        // 备好以前先不画。道具要出场了还没好，就当场建。
        guard sparks != nil || stage.showTime > 1.2 else { return }
        if renderer.fireworkPass == nil { renderer.fireworkPass = sparks }
        renderer.firework = stage.fireworkSample
        if sparks == nil { sparks = renderer.fireworkPass }
    }

    private func tick() {
        guard let stage, !suspended else { stage?.resetShake(); stop(); return }
        let now = CACurrentMediaTime()
        if now >= checkAt { reflow(); checkAt = now+1 }
        stage.advance(max(0,min(now-lastTick,0.05)),now:now)
        lastTick = now
        guard let panel, stage.motion != nil else { return }
        let rect = layout.frame(stage)
        let view = layout.view(rect,root:layout.root(stage))
        let compact = stage.step == .sit
        let rebuild = renderer?.view.width != view.width || renderer?.view.height != view.height ||
            renderer?.compact != compact || renderer?.festive != stage.festival
        let change = rebuild || panel.frame != rect || layer.contentsScale != layout.scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        do {
            if rebuild {
                let car = renderer?.scene.car
                let reuse = renderer?.compact == compact && renderer?.festive == stage.festival ? renderer?.scene : nil
                let fine = reuse != nil && stage.fireworkBox != nil ? renderer?.fine : nil
                if let error = renderer?.finish() { throw error }
                renderer = nil
                renderer = try Renderer(stage,view:view,program:program,compact:compact,car:car,reuse:reuse,fine:fine)
                if compact { DispatchQueue.main.async { malloc_zone_pressure_relief(nil,0) } }
            }
            guard let renderer else { return }
            if change {
                if drag == nil { panel.ignoresMouseEvents = true }
                if panel.frame != rect { panel.setFrame(rect,display:false) }
                if rebuild || layer.contentsScale != layout.scale {
                    layer.contentsScale = layout.scale
                    layer.drawableSize = CGSize(width:view.width,height:view.height)
                }
            }
            bubble(stage,rect)
            light(stage,renderer)
            layer.presentsWithTransaction = change
            guard let drawable = layer.nextDrawable() else { return }
            try renderer.draw(stage,view:view,into:drawable.texture,drawable:drawable,sync:change)
            frames += 1
            track()
            if rate != stage.fps { resume() }
        } catch { stage.fail(error) }
    }

    // 非激活面板只在主动叫出或点回选带时接键盘。
    func keys(_ on: Bool) {
        guard let panel else { return }
        if on {
            guard wantsKeys else { return }
            panel.takesKeys = true
            panel.makeKey()
        } else {
            wantsKeys = false; panel.takesKeys = false
            if panel.isKeyWindow { panel.resignKey() }
        }
    }
    func requestKeys() { wantsKeys = true }

    private func hit(_ p: NSPoint, rest: Bool = false) -> StageHit? {
        guard let panel, let renderer, let stage, panel.frame.contains(p) else { return nil }
        let local = panel.convertPoint(fromScreen:p)
        if let box = alert?.superlayer, stage.note != nil, box.frame.contains(local) { return .notice }
        let view = renderer.view
        let x = Float(local.x/panel.frame.width)*Float(view.width)
        let y = Float(1-local.y/panel.frame.height)*Float(view.height)
        let visible = renderer.contains(Int(x),Int(y))
        guard visible || rest && stage.hover != nil else { return nil }
        let hit = stage.pick(SIMD2(x,y),in:view,rest:rest)
        if !visible, hit != stage.hover.map(StageHit.tape) { return nil }
        return hit
    }
    private func track(_ event: NSEvent? = nil) {
        guard let stage, let panel, let renderer, !suspended, drag == nil else { return }
        let p = NSEvent.mouseLocation
        let moved = lastPoint != p
        if moved {
            lastPoint = p; keyboard = false; mouseTime = stage.time
        }
        let target = hit(p)
        if panel.ignoresMouseEvents != (target == nil) { panel.ignoresMouseEvents = target == nil }
        if stage.step == .browse {
            // 方向键翻页后，键盘焦点和鼠标实际停留的位置可能不同。
            var slot: Int?
            if case .tape(let i) = target ?? hit(p,rest:true) { slot = i }
            overTape = slot != nil
            if !keyboard { stage.point(slot) }
            if moved && (target != nil || slot != nil) { stage.touch() }
        }
        // 视线可以越过透明面板，点击仍只认上面的像素命中。
        let frame = panel.frame, margin = layout.ppu * 1.3
        func cursor(at point: NSPoint) -> SIMD2<Float>? {
            guard stage.time-mouseTime < 2.25, frame.insetBy(dx:-margin,dy:-margin).contains(point),
                  layout.area.contains(point), let motion = stage.motion else { return nil }
            let v = renderer.view
            let q = panel.convertPoint(fromScreen:point)
            let pixel = SIMD2(Float(q.x/frame.width)*Float(v.width),Float(1-q.y/frame.height)*Float(v.height))
            return v.cursor(pixel,motion:motion)
        }
        let targetPoint = cursor(at:p)
        stage.look(targetPoint)
        guard stage.step == .sit, stage.playing, moved || event != nil else { return }
        let stamp = event?.timestamp ?? CACurrentMediaTime()
        guard targetPoint != nil else { stage.trackShake(nil,at:stamp); return }
        guard NSEvent.pressedMouseButtons == 0 else { stage.resetShake(); return }
        // 面板内外都取事件发生时的屏幕坐标。漏掉事件时，绘制帧上的当前位置兜底。
        let at = event?.cgEvent?.unflippedLocation ?? p
        stage.trackShake(at == p ? targetPoint : cursor(at:at),at:stamp)
    }
    fileprivate func handle(_ event: NSEvent) -> Bool {
        guard let stage, let panel else { return false }
        let mods = event.modifierFlags
        switch event.type {
        case .keyDown:
            guard panel.takesKeys, mods.intersection([.command,.control,.option]).isEmpty else { return false }
            guard stage.key(event.keyCode,repeat:event.isARepeat) else { return false }
            keyboard = true
        case .mouseMoved: track(event)
        case .otherMouseDown: stage.resetShake(); return false
        case .leftMouseDragged,.leftMouseUp:
            stage.resetShake()
            guard let drag else { return true }
            let point = panel.convertPoint(toScreen:event.locationInWindow)
            if drag.moved || hypot(point.x-drag.start.x,point.y-drag.start.y) >= 4 {
                self.drag?.moved = true
                reflow(dragTo:point)
                let rect = layout.frame(stage)
                if rect.size == panel.frame.size && panel.frame.origin != rect.origin {
                    panel.setFrameOrigin(rect.origin)
                }
            }
            if event.type == .leftMouseUp {
                let click = self.drag?.moved == false
                endDrag()
                if click { stage.tap(drag.hit) }
            }
        case .leftMouseDown,.rightMouseDown,.scrollWheel:
            stage.resetShake()
            if event.type == .scrollWheel && drag != nil { return true }
            endDrag()
            let point = panel.convertPoint(toScreen:event.locationInWindow)
            guard let target = hit(point) else { return true }
            if event.type == .scrollWheel {
                guard stage.choosing, !mods.contains(.control) else { return true }
                if event.timestamp-wheelTime > 0.25 { wheel = 0 }
                requestKeys(); keys(true)
                wheelTime = event.timestamp
                let x = event.scrollingDeltaX, y = event.scrollingDeltaY
                wheel -= (abs(x)>abs(y) ? x : y)*(event.hasPreciseScrollingDeltas ? 1 : 45)
                if abs(wheel) > 40 { stage.turn(wheel > 0 ? 1 : -1); wheel = 0 }
            } else if event.type == .rightMouseDown || mods.contains(.control) {
                stage.hold(true)
                defer { stage.hold(false) }
                stage.onEvent?(.menu(point))
            } else if stage.step == .browse || stage.step == .sit {
                switch target {
                case .car,.actor,.button:
                    let at = layout.origin(layout.root(stage))
                    let offset = NSPoint(x:(point.x-at.x)/layout.ppu,y:(point.y-at.y)/layout.ppu)
                    drag = Drag(hit:target,start:point,offset:offset)
                    stage.hold(true)
                    panel.ignoresMouseEvents = false
                default: stage.tap(target)
                }
            } else {
                stage.tap(target)
            }
        default: return false
        }
        return true
    }

    private func bubble(_ stage: Stage, _ rect: NSRect) {
        guard let note = stage.note else {
            alert?.superlayer?.removeFromSuperlayer(); alert = nil; previousMessage = ""; return
        }
        let key = "\(rect.width) \(layer.contentsScale) "+note.text+"\n"+(note.button ?? "")
        if key == previousMessage, let box = alert?.superlayer {
            let place = layout.bubble(stage,in:rect,size:box.frame.size)
            if place != box.frame {
                CATransaction.begin(); CATransaction.setDisableActions(true)
                box.frame = place
                CATransaction.commit()
            }
            return
        }
        previousMessage = key
        let label = alert ?? CATextLayer()
        let text = NSMutableAttributedString(string:note.text,attributes:[.font:NSFont.systemFont(ofSize:13,weight:.medium),.foregroundColor:NSColor.white])
        if let button = note.button {
            text.append(NSAttributedString(string:"    "+button,attributes:[.font:NSFont.systemFont(ofSize:13,weight:.bold),.foregroundColor:NSColor(calibratedRed:1,green:0.68,blue:0.38,alpha:1)]))
        }
        let w = min(rect.width-36,ceil(text.size().width))
        let h = ceil(text.boundingRect(with:NSSize(width:w,height:200),options:[.usesLineFragmentOrigin,.usesFontLeading]).height)
        let box = CALayer()
        box.frame = layout.bubble(stage,in:rect,size:NSSize(width:w+24,height:h+16))
        box.backgroundColor = NSColor(calibratedWhite:0.09,alpha:0.95).cgColor
        box.cornerRadius = 12
        label.frame = CGRect(x:12,y:8,width:w,height:h+1)
        label.isWrapped = true; label.alignmentMode = .center; label.contentsScale = layer.contentsScale
        label.string = text
        alert?.superlayer?.removeFromSuperlayer()
        box.addSublayer(label); layer.addSublayer(box)
        alert = label
    }
}
