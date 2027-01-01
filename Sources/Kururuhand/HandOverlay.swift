import AppKit
import Combine
import QuartzCore

enum HandSize: String, CaseIterable {
    case off, small, medium
    static let key = "handSize"
    static var current: HandSize { UserDefaults.standard.string(forKey: key).flatMap(HandSize.init) ?? .medium }
    var name: String { [L("Off", "關閉"), L("S", "小"), L("M", "中")][Self.allCases.firstIndex(of: self)!] }
    var scale: CGFloat { self == .small ? 0.32 : 0.44 }
}

/// The hand sleeps on the HUD (HomeHandView) and flies out from there to work. This layer floats over the whole screen. It is only a drawing and ignores clicks, and ScreenReader leaves out our own app, so it never hides text.
@MainActor
final class HandOverlay {
    private unowned let engine: Engine
    private weak var hud: NSWindow?
    private let home: HomeHandView?
    private let window: NSPanel
    let root = CALayer()                              // Origin top left, like cursor coordinates
    private let hand: HandLayer
    private let ghosts: [HandLayer]
    private let aim = CAShapeLayer(), ring = CAShapeLayer(), sparks = CAShapeLayer(), rope = CAShapeLayer(), tag = CATextLayer()
    private let drops: [CAShapeLayer]
    private let sign = WorkSign()
    private(set) var signed = 0.0                     // How visible the “working” sign is
    private var link: CADisplayLink?
    private var watches: [AnyCancellable] = []
    private var last = 0.0, clock = 0.0
    private var visible = 0.0                         // Fades in and out while the HUD is hidden
    private(set) var onCursor = 0.0                   // 0 = asleep on the HUD, 1 = follows the cursor
    private var nippedAt = -9.0, bubbleUntil = 0.0, wasStuck = false
    private var pressedAt = -9.0, pressPoint = CGPoint.zero
    private(set) var motion = ToolMotion()
    private var sweep = RadarSweep(), sweepClock = 0.0
    private var searching = 0.0                       // How long it has looked for something
    private var target: CGRect?, lockedAt = -9.0      // Aiming frame
    private var lift = 0.0                            // The hammer lines up with the top of the button, not its centre
    private var hitAt = -9.0, hitPoint = CGPoint.zero
    private var trail: [HandLayer.Pose] = []
    private var follow = 1.0, anchor = CGPoint.zero

    init(engine: Engine, art: HandParts, hud: NSWindow?, home: HomeHandView? = nil) {
        self.engine = engine
        self.hud = hud
        self.home = home
        hand = HandLayer(parts: art)
        ghosts = (0..<3).map { _ in HandLayer(parts: art) }
        drops = (0..<4).map { _ in CAShapeLayer() }
        window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let view = NSView()
        root.isGeometryFlipped = true
        view.layer = CALayer()
        view.wantsLayer = true
        view.layer?.addSublayer(root)                 // Not used as the view's own layer: AppKit would reset isGeometryFlipped
        window.contentView = view

        for l in [aim, ring, sparks] {
            l.fillColor = nil
            l.strokeColor = CGColor(srgbRed: 0.953, green: 0.655, blue: 0.07, alpha: 1)
            l.lineWidth = 4
            l.lineCap = .round
            l.lineJoin = .round
        }
        ring.path = CGPath(ellipseIn: CGRect(x: -25, y: -25, width: 50, height: 50), transform: nil)
        rope.strokeColor = CGColor(srgbRed: 1, green: 0.42, blue: 0.62, alpha: 0.9)
        rope.fillColor = nil
        rope.lineWidth = 4
        rope.lineCap = .round
        tag.fontSize = 15
        tag.alignmentMode = .center
        tag.backgroundColor = CGColor(srgbRed: 0.88, green: 0.22, blue: 0.5, alpha: 1)
        tag.cornerRadius = 12
        tag.bounds = CGRect(x: 0, y: 0, width: 104, height: 24)
        tag.contentsScale = 2
        for d in drops {
            d.path = CGPath(ellipseIn: CGRect(x: -4, y: -6, width: 8, height: 12), transform: nil)
            d.fillColor = CGColor(srgbRed: 0.27, green: 0.63, blue: 1, alpha: 1)
        }
        for l in [sign, aim, ring, sparks, rope, tag] as [CALayer] + ghosts + [hand] + drops { root.addSublayer(l) }

        engine.onPress = { [weak self] in self?.press() }
        engine.toolReady = { [weak self] t in
            guard let self, HandSize.current != .off else { return true }
            return motion.tool == t && motion.p == 4
        }
        engine.onNip = { [weak self] in self.map { $0.nippedAt = $0.clock } }
        // The sleeping hand floats too, so keep drawing while the HUD is visible
        let wake: [NSNotification.Name] = [NSWindow.didChangeOcclusionStateNotification, UserDefaults.didChangeNotification]
        watches = wake.map { NotificationCenter.default.publisher(for: $0).receive(on: RunLoop.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.start() } } }
        watches.append(engine.$phase.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.start() } })
    }

    func press() { press(at: cursor, tool: engine.tool) }
    func press(at p: CGPoint, tool: HandTool) {
        pressedAt = tool == .fingers ? clock : -9
        pressPoint = p
        motion.strike(tool)
    }

    private var cursor: CGPoint { CGEvent(source: nil)?.location ?? .zero }     // Origin top left

    private var docked: Bool { hud?.isVisible == true }
    /// Top left of the HUD in cursor coordinates
    private var hudCorner: CGPoint {
        guard let f = hud?.frame, let top = NSScreen.screens.first?.frame.maxY else { return .zero }
        return CGPoint(x: f.minX, y: top - f.maxY)
    }
    private var needed: Bool {
        engine.phase.handWorks || onCursor > 0 || signed > 0 || visible > 0 && !docked
            || HandSize.current != .off && docked && hud?.occlusionState.contains(.visible) == true
    }

    private func start() {
        guard link == nil, needed, let screen = NSScreen.screens.first else { return }
        last = 0
        link = screen.displayLink(target: self, selector: #selector(frame(_:)))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func frame(_ l: CADisplayLink) {
        let dt = last == 0 ? 1 / 60 : min(l.timestamp - last, 0.05)
        last = l.timestamp
        let c = cursor, corner = hudCorner, tip = home?.tipNow ?? HomeHandView.tip
        tick(dt: dt, cursor: c, perch: CGPoint(x: corner.x + tip.x, y: corner.y + tip.y),
             phase: engine.phase, fighting: engine.fighting, manual: engine.manual,
             tool: engine.tool, aim: engine.aim, docked: docked, hud: docked ? hud.map { CGRect(origin: corner, size: $0.frame.size) } : nil,
             top: NSScreen.screens.first.map { $0.frame.maxY - $0.visibleFrame.maxY } ?? 0)
        let size = HandSize.current, since = clock - nippedAt
        home?.tick(dt: dt, cursor: CGPoint(x: c.x - corner.x, y: c.y - corner.y), motion: motion,
                   grip: since < 0.07 ? since / 0.07 : max(0, 1 - (since - 0.07) / 0.2), shown: size != .off && onCursor <= 0,
                   jumpy: engine.phase == .teaching || engine.phase == .learned ? 0 : Steering.jumpyNow,
                   still: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        talk()

        let out = onCursor > 0 || signed > 0 || clock - pressedAt < 0.5 || clock - hitAt < 0.5
        if out != window.isVisible {
            if out, let screen = NSScreen.screens.first {
                window.setFrame(screen.frame, display: true)
                root.frame = CGRect(origin: .zero, size: screen.frame.size)
                window.orderFrontRegardless()
            } else { window.orderOut(nil) }
        }
        let busy = out || engine.phase.handWorks || motion.p > 0 && motion.p != 4 || home?.scared == true || since < 0.4
        let fps: CAFrameRateRange = busy ? .default : .init(minimum: 24, maximum: 30, preferred: 30)      // Save power while it only floats
        if l.preferredFrameRateRange != fps { l.preferredFrameRateRange = fps }
        if !needed, !out {
            l.invalidate()
            link = nil
        }
    }

    /// Keep each line for at least 2.5 s so it does not just flash
    private func talk() {
        var stuck = false
        if case .stuck = engine.prompt { stuck = true }
        let say = engine.fighting && engine.phase.handWorks && !engine.manual ? L("Let go!", "放手！") : home?.scared == true ? L("Hey!", "做甚麼？") : stuck && !wasStuck ? L("A little help?", "請幫個忙") : nil
        wasStuck = stuck
        if let say {
            bubbleUntil = clock + 2.5
            if engine.bubble != say { engine.bubble = say }
        } else if engine.bubble != nil, clock > bubbleUntil { engine.bubble = nil }
    }

    /// Draws one frame. All state comes from outside, so tests can step through it.
    func tick(dt: Double, cursor: CGPoint, perch: CGPoint, phase: Engine.Phase, fighting: Bool, manual: Bool,
              tool: HandTool = .fingers, aim want: CGRect? = nil, docked: Bool = true, hud: CGRect? = nil, top: CGFloat = 0) {
        clock += dt
        let t = clock, size = HandSize.current
        let working = phase.handWorks && !manual
        func approach(_ v: Double, _ on: Bool, _ time: Double) -> Double { min(1, max(0, v + (on ? dt : -dt) / time)) }
        visible = size == .off ? 0 : docked ? 1 : approach(visible, working, 0.25)
        if size == .off { onCursor = 0 } else if docked { onCursor = approach(onCursor, working, 0.35) }
        else if working { onCursor = 1 } else if visible <= 0 { onCursor = 0 }

        signed = approach(signed, working, 0.12)
        // The radar only comes out after half a second of looking
        searching = working && tool == .radar ? searching + dt : 0
        let next: HandTool = !working ? .fingers
            : tool == .radar && searching < 0.5 ? .fingers : tool
        motion.step(dt, want: next, hurry: next == .fingers && t - pressedAt < 0.4)
        if motion.hit { hitAt = t; hitPoint = pressPoint; target = nil }   // Contact: hide the frame
        let sweeping = motion.tool == .radar && motion.p == 4 && next == .radar
        sweepClock = sweeping ? sweepClock + dt : 0
        sweep.angle += (sin(sweepClock * 3.4) * -29 - sweep.angle) * min(1, dt * 9)
        sweep.beam = approach(sweep.beam, sweeping, 0.1)
        sweep.wave += dt * 2.8
        if let want { if target != want { target = want; lockedAt = t } } else if !motion.striking { target = nil }
        if !motion.striking {
            let top = motion.tool == .hammer ? (target.map { $0.height / 2 - 10 } ?? 0) : 0
            lift += (top - lift) * min(1, dt * 12)
        }

        // Slides to the cursor, no jumps
        follow = working ? follow + dt : 0
        let goal = cursor
        if onCursor <= 0.05 { anchor = goal; follow = 1 }
        let glue = working ? min(1, dt * (10 + 400 * follow * follow)) : min(1, dt * 9)
        if working { anchor = CGPoint(x: anchor.x + (goal.x - anchor.x) * glue, y: anchor.y + (goal.y - anchor.y) * glue) }     // Goes home from where it stopped
        let k = onCursor * onCursor * (3 - 2 * onCursor)
        let scale = HomeHandView.scale + ((size == .off ? HandSize.small.scale : size.scale) - HomeHandView.scale) * k
        var pose = HandLayer.Pose()
        pose.p = motion.p
        pose.tool = motion.tool
        pose.reach = k
        pose.sweep = sweep
        pose.tip = CGPoint(x: perch.x + (anchor.x - perch.x) * k, y: perch.y + (anchor.y - lift - perch.y) * k)
        let since = t - pressedAt
        pose.press = since < 0.06 ? max(0, since / 0.06) : max(0, 1 - (since - 0.06) / 0.3)
        pose.grip = pose.press
        var speed = 0.0
        if let old = trail.last {
            let vx = (pose.tip.x - old.tip.x) / dt, vy = (pose.tip.y - old.tip.y) / dt
            speed = hypot(vx, vy)
            let lean = min(0.32, max(-0.32, vx * 0.00028))
            pose.angle = old.angle + (lean - old.angle) * min(1, dt * 14)     // Avoid jumping frame by frame
        }
        trail.append(pose)
        if trail.count > 12 { trail.removeFirst() }

        let tug = fighting && working
        if tug {
            pose.grip = 0.8
            pose.angle += sin(t * 47) * 0.05 - 0.1
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sign.show(root.bounds.size, cursor: cursor, hud: hud, top: top, opacity: signed)
        hand.isHidden = onCursor <= 0
        if !hand.isHidden { hand.show(pose, scale: scale, opacity: visible) }
        for (i, g) in ghosts.enumerated() {
            let back = trail.count - 1 - (i + 1) * 3
            g.isHidden = speed < 500 || back < 0 || k < 0.2
            if !g.isHidden { g.show(trail[back], scale: scale, opacity: visible * (0.16 - Double(i) * 0.04)) }
        }
        let pulse = since / 0.42
        ring.isHidden = pulse >= 1 || visible == 0
        if !ring.isHidden {
            ring.position = pressPoint
            ring.setAffineTransform(CGAffineTransform(scaleX: 0.5 + pulse, y: 0.5 + pulse))
            ring.opacity = Float(1 - pulse)
        }
        let hard = motion.tool == .hammer, blow = (t - hitAt) / (hard ? 0.38 : 0.26)
        sparks.isHidden = blow >= 1 || visible == 0
        if !sparks.isHidden {
            sparks.path = Self.burst(hard ? 38 : 24, hard: hard)
            sparks.lineWidth = hard ? 6 : 4
            sparks.position = CGPoint(x: hitPoint.x, y: hitPoint.y - (hard ? lift : 0))
            sparks.setAffineTransform(CGAffineTransform(scaleX: 0.75 + blow / 2, y: 0.75 + blow / 2))
            sparks.opacity = Float(1 - blow)
        }
        aim.isHidden = target == nil || !working || visible == 0
        if let r = target, !aim.isHidden {
            let q = min(1, (t - lockedAt) / 0.22), z = 1 + 0.55 * pow(1 - q, 3)
            aim.path = Self.corners(r.size)
            aim.position = CGPoint(x: r.midX, y: r.midY)
            aim.setAffineTransform(CGAffineTransform(rotationAngle: 0.16 * (1 - q)).scaledBy(x: z, y: z))
            aim.opacity = Float(min(1, q * 2))
        }
        rope.isHidden = !tug
        tag.isHidden = !tug || docked                        // If the HUD is visible it does the talking; text stuck to a flying hand is unreadable
        if tug {
            let end = CGPoint(x: pose.tip.x + 120, y: pose.tip.y + 80 + sin(t * 9) * 5)
            let path = CGMutablePath()
            path.move(to: pose.tip)
            path.addQuadCurve(to: end, control: CGPoint(x: pose.tip.x + 60, y: pose.tip.y + 40 + sin(t * 70) * 5))
            rope.path = path
            tag.string = L("Let go!", "放手！")
            tag.position = CGPoint(x: end.x + 40, y: end.y)
        }
        for (i, d) in drops.enumerated() {
            d.isHidden = !tug
            guard tug else { continue }
            let u = (t * 1.7 + Double(i) * 0.27).truncatingRemainder(dividingBy: 1), a = -2.5 + Double(i) * 0.5
            let r = (60 + 50 * u) * scale / 0.42
            d.position = CGPoint(x: pose.tip.x + 75 * scale / 0.42 + cos(a) * r, y: pose.tip.y - 105 * scale / 0.42 + sin(a) * r)
            d.setAffineTransform(CGAffineTransform(rotationAngle: a + .pi / 2))
            d.opacity = Float(1 - u)
        }
        CATransaction.commit()
    }

    /// Four corners around the target, origin at the centre
    private static func corners(_ size: CGSize) -> CGPath {
        let p = CGMutablePath(), x = size.width / 2, y = size.height / 2, arm = min(13, min(x, y) * 0.7)
        for (a, b) in [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)] {
            p.move(to: CGPoint(x: a * x, y: b * (y - arm)))
            p.addLine(to: CGPoint(x: a * x, y: b * y))
            p.addLine(to: CGPoint(x: a * (x - arm), y: b * y))
        }
        return p
    }

    /// Impact lines that burst out on both sides
    private static func burst(_ w: Double, hard: Bool) -> CGPath {
        let p = CGMutablePath()
        for s in [-1.0, 1] {
            for (a, b, c, e) in [(0.0, 1.0, 0.0, 0.0), (-0.02, 0.86, 0.16, 0.42), (-0.1, 0.6, 0.3, 0.86)] {
                p.move(to: CGPoint(x: s * (w + a * 70), y: -c * 70))
                p.addLine(to: CGPoint(x: s * (w + b * (hard ? 62 : 42)), y: -e * (hard ? 70 : 46)))
            }
        }
        return p
    }
}
