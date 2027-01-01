import AppKit
import QuartzCore

/// A transparent layer over the HUD: the robot hand sleeps at the top right, and a soft hand reaches in from the right to press buttons. Ignores clicks.
@MainActor
final class HomeHandView: NSView {
    static let scale = 118.0 / 456
    /// Where the fingertip is on the HUD (origin top left)
    static let tip = CGPoint(x: 220 + 93 * scale, y: 461 * scale - 2)

    private let root = CALayer(), shade = CALayer(), soft = CALayer()
    private var hand: HandLayer?
    private var drift = CGPoint.zero, speed = CGVector.zero, clock = 0.0, last: CGPoint?
    private(set) var scared = false
    private var target: CGPoint = .zero

    init(art: HandParts?) {
        super.init(frame: .zero)
        layer = CALayer()
        wantsLayer = true
        layer?.cornerRadius = 18
        layer?.masksToBounds = true
        root.isGeometryFlipped = true
        layer?.addSublayer(root)
        shade.shadowColor = .black
        shade.shadowOpacity = 0.5
        shade.shadowRadius = 5
        shade.shadowOffset = CGSize(width: -3, height: 6)
        root.addSublayer(shade)
        if let art {
            let h = HandLayer(parts: art)
            h.shadowColor = CGColor(srgbRed: 0.71, green: 0.776, blue: 0.95, alpha: 1)      // Black fingers need a light edge on a dark background
            h.shadowOpacity = 1
            h.shadowRadius = 3
            h.shadowOffset = .zero
            shade.addSublayer(h)
            hand = h
        }
        buildSoft()
        root.addSublayer(soft)
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.frame = bounds
        CATransaction.commit()
    }

    /// cursor: position on the HUD (origin top left)
    func tick(dt: Double, cursor: CGPoint, motion: ToolMotion, grip: Double, shown: Bool, jumpy: Int, still: Bool) {
        clock += dt
        func lim(_ v: Double, _ a: Double, _ z: Double) -> Double { max(a, min(z, v)) }
        let dx = cursor.x - 280, dy = cursor.y - 58, near = hypot(dx, dy)
        let scare = [0, 65, 85, 130][max(0, min(3, jumpy))]              // The jumpier, the sooner it shrinks back
        scared = shown && jumpy > 0 && near < Double(scare) * (scared ? 1.45 : 1)
        if still {
            drift = scared ? CGPoint(x: 38, y: -34) : .zero
            speed = .zero
        } else {
            if let l = last {
                speed.dx += lim(cursor.x - l.x, -30, 30) * 2.2
                speed.dy += lim(cursor.y - l.y, -30, 30) * 2.2
            }
            let to = scared ? CGPoint(x: 38, y: -34)
                // Idle: floats slowly. Two waves that never line up, so it does not look repeated; towards the top right because there is text at the bottom left
                : CGPoint(x: 5 + sin(clock * 1.1) * 9 + sin(clock * 0.43) * 4 + lim(dx / 70, -4, 3),
                          y: -5 + sin(clock * 1.7 + 1) * 9 + sin(clock * 0.61) * 3 + lim(dy / 90, -3, 2))
            speed.dx += ((to.x - drift.x) * 42 - speed.dx * 8) * dt
            speed.dy += ((to.y - drift.y) * 42 - speed.dy * 8) * dt
            drift = CGPoint(x: lim(drift.x + speed.dx * dt, -11, 40), y: lim(drift.y + speed.dy * dt, -36, 8))
        }
        last = cursor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.isHidden = !shown
        if shown {
            var p = HandLayer.Pose()
            p.tip = CGPoint(x: Self.tip.x + drift.x, y: Self.tip.y + drift.y)
            if scared, jumpy == 3, !still { p.tip.x += sin(clock * 47) * 2.5; p.tip.y += sin(clock * 39) * 2 }      // Shrinks aside and trembles
            p.angle = lim(drift.x * 0.45, -5, 7) * .pi / 180
            p.p = motion.p
            p.tool = motion.tool
            p.grip = grip
            hand?.show(p, scale: Self.scale, opacity: 1)
        }
        CATransaction.commit()
    }
    /// Where the fingertip is now. Flying out starts here
    var tipNow: CGPoint { CGPoint(x: Self.tip.x + drift.x, y: Self.tip.y + drift.y) }

    // MARK: The soft hand (1 unit in the picture = 0.2 pt, fingertip at (268, 271))

    private func buildSoft() {
        func add(_ d: String, _ fill: CGColor) {
            let l = CAShapeLayer()
            l.path = Self.path(d)
            l.fillColor = fill
            l.strokeColor = CGColor(srgbRed: 0.149, green: 0.137, blue: 0.145, alpha: 1)
            l.lineWidth = 13
            l.lineJoin = .round
            l.lineCap = .round
            soft.addSublayer(l)
        }
        add("M384 338C392 366 414 390 442 391C460 391 474 382 480 370", CGColor(srgbRed: 0.765, green: 0.616, blue: 0.27, alpha: 1))
        add("M1700 712C1480 630 1240 492 1020 370C900 306 800 254 700 206C640 177 590 159 520 158C440 155 372 168 322 190C284 208 254 234 249 256C247 268 256 271 272 271C298 273 322 279 343 288C335 304 336 322 348 333C372 345 432 346 474 374C508 402 540 442 590 485C652 536 740 584 830 621C900 650 960 667 1020 680C1240 726 1480 800 1700 900Z",
            CGColor(srgbRed: 0.867, green: 0.718, blue: 0.357, alpha: 1))
        soft.shadowColor = .black
        soft.shadowOpacity = 0.45
        soft.shadowRadius = 4
        soft.shadowOffset = CGSize(width: 0, height: 5)
        soft.isHidden = true
    }
    private static func path(_ d: String) -> CGPath {
        let p = CGMutablePath(), scan = Scanner(string: d)
        scan.charactersToBeSkipped = CharacterSet(charactersIn: " ,")
        func pt() -> CGPoint { CGPoint(x: scan.scanDouble() ?? 0, y: scan.scanDouble() ?? 0) }
        while let c = scan.scanCharacter() {
            switch c {
            case "M": p.move(to: pt())
            case "C":
                let a = pt(), b = pt()
                p.addCurve(to: pt(), control1: a, control2: b)
            default: p.closeSubpath()
            }
        }
        return p
    }

    /// The button moved, so the soft hand follows
    func aimSoft(at p: CGPoint) {
        target = p
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        soft.position = p
        CATransaction.commit()
    }

    /// The soft hand is on screen
    var poking: Bool { !soft.isHidden }

    /// Reaches in from the right, pokes p and pulls back. The button does not wait for it
    func poke(at p: CGPoint) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        aimSoft(at: p)
        soft.isHidden = false
        let far = Double(bounds.width - p.x) + 48
        func t(_ x: Double, _ y: Double, _ deg: Double) -> CATransform3D {
            // Rotates around the 70% / 60% point of the picture
            CATransform3DMakeAffineTransform(CGAffineTransform(translationX: x, y: y).scaledBy(x: 0.2, y: 0.2)
                .translatedBy(x: 1190 - 268, y: 540 - 271).rotated(by: deg * .pi / 180).translatedBy(x: -1190, y: -540))
        }
        let a = CAKeyframeAnimation(keyPath: "transform")
        a.values = [t(far, 4, 9), t(4, -5, 9), t(0, 2, 0), t(0, 2, 0), t(3, -6, 9), t(far, 2, 9)]
        a.keyTimes = [0, 0.26, 0.38, 0.52, 0.66, 1]
        a.duration = 0.5
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { if self?.soft.animation(forKey: "poke") == nil { self?.soft.isHidden = true } }
        }
        soft.add(a, forKey: "poke")
        CATransaction.commit()
    }
}
