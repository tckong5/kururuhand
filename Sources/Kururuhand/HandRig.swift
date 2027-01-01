import AppKit
import QuartzCore

enum HandTool { case fingers, stamp, hammer, radar }

/// The parts of the hand (Assets/Rig, made by Tools/hand/export.py). Coordinates follow the drawing: 456×480, origin top left.
struct HandParts {
    struct Node: Decodable {
        var name: String?, at: [CGFloat]?, img: String?, box: [CGFloat]?, kids: [Node]?
    }
    let tree: Node
    let images: [String: CGImage]
    init?(folder: URL) {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent("rig.json")),
              let t = try? JSONDecoder().decode(Node.self, from: d) else { return nil }
        var found: [String: CGImage] = [:]
        func load(_ n: Node) -> Bool {
            if let i = n.img {
                guard let c = NSImage(contentsOf: folder.appendingPathComponent(i + ".png"))?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                else { return false }
                found[i] = c
            }
            return (n.kids ?? []).allSatisfy(load)
        }
        guard load(t) else { return nil }
        (tree, images) = (t, found)
    }
}

/// Progress. p: 0 fingers open, 1 closed, 2 fingers folded away, 3 fingertip open, 4 tool out, 4…5 the tool acts.
struct ToolMotion {
    private(set) var p = 0.0
    private(set) var tool = HandTool.stamp
    private(set) var striking = false                // Pressed, and the tool has not finished yet
    private(set) var hit = false                     // true only for the frame of contact

    /// When the tool makes contact (after 4)
    static func contact(_ t: HandTool) -> Double { t == .hammer ? 0.22 : 0.4 }

    mutating func strike(_ t: HandTool) {
        guard t == .stamp || t == .hammer else { return }
        if p > 4 { p = 4 }
        if t != tool, p > 3 { p = 3 }                // In a hurry to strike, so do not put the last tool away slowly
        tool = t
        striking = true
    }

    mutating func step(_ dt: Double, want: HandTool, hurry: Bool) {
        hit = false
        var left = dt * (striking && p < 4 ? 4 : hurry ? 3 : 1)
        while left > 1e-9 {
            if striking, p >= 4 {
                // A raised hammer strikes twice as fast; the stamp lands exactly when the comment is pasted
                let c = 4 + Self.contact(tool), before = p < c
                let rate = tool == .stamp ? 1 / 0.7 : (before ? 2 : 1) / 0.82
                let end = before ? c : 5
                let go = min(left, (end - p) / rate)
                p += go * rate
                left -= go
                if p >= end - 1e-9 {
                    p = end
                    if before { hit = true } else { p = 4; striking = false }
                }
                continue
            }
            let goal: Double = striking || (want != .fingers && (want == tool || p <= 3)) ? 4 : want == .fingers ? 0 : 3
            if goal == 4, !striking { tool = want }
            guard p != goal else { return }
            let up = goal > p, seg = up ? Int(p) : Int(p.rounded(.up)) - 1
            let out = tool == .hammer ? 0.64 : tool == .radar ? 0.56 : 0.24
            let time = up ? [0.07, 0.15, 0.15, out][seg] : [0.08, 0.15, 0.13, 0.17][seg]
            let end = Double(up ? seg + 1 : seg)
            let go = min(left, abs(end - p) * time)
            p += (up ? go : -go) / time
            left -= go
            if abs(p - end) < 1e-9 { p = end }
        }
    }
}

/// Where the radar is sweeping
struct RadarSweep {
    var angle = 0.0, beam = 0.0, wave = 0.0
    /// The timeline of the drawing, for comparing pictures
    init(t: Double = 0) {
        let lock = 0.62
        angle = t < 0.24 ? mix(0, -29, ss(t / 0.24)) : t < lock ? mix(-29, 30, ss((t - 0.24) / (lock - 0.24)))
            : t < 0.84 ? 30 : mix(30, 0, ss((t - 0.84) / 0.16))
        beam = t <= 0 ? 0 : ss(t / 0.06) * (1 - ss((t - lock) / 0.05))
        wave = min(t, lock) * 5
    }
}

private func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
private func cl(_ t: Double) -> Double { max(0, min(1, t)) }
private func ss(_ t: Double) -> Double { let t = cl(t); return t * t * (3 - 2 * t) }
private func pop(_ v: Double, _ k: Double = 0.16) -> Double { let v = cl(v); return v >= 1 ? 1 : ss(v) + k * sin(.pi * v) * v }

private extension CGAffineTransform {
    static func move(_ x: Double, _ y: Double) -> Self { .init(translationX: x, y: y) }
    func move(_ x: Double, _ y: Double) -> Self { translatedBy(x: x, y: y) }
    func turn(_ deg: Double, _ x: Double = 0, _ y: Double = 0) -> Self {
        translatedBy(x: x, y: y).rotated(by: deg * .pi / 180).translatedBy(x: -x, y: -y)
    }
    func size(_ x: Double, _ y: Double) -> Self { scaledBy(x: x, y: y) }
}

/// One hand. tip is the point that touches things (fingertip / stamp / hammer face).
@MainActor
final class HandLayer: CALayer {
    struct Pose { var tip = CGPoint.zero, angle = 0.0, grip = 0.0, press = 0.0, p = 0.0, tool = HandTool.stamp, reach = 0.0, sweep = RadarSweep() }

    private var parts: [String: [CALayer]] = [:]
    private var clip: CAShapeLayer?
    private var arcs: [CAShapeLayer] = []
    private var dishShape = [-1.0, -1, -1]

    init(parts art: HandParts) {
        super.init()
        anchorPoint = .zero
        build(art.tree, art, into: self)
        for _ in 0..<3 {
            let a = CAShapeLayer()
            a.fillColor = nil
            a.strokeColor = Self.color(0xf3b71c)
            a.lineWidth = 6
            a.lineCap = .round
            parts["beam"]?.first?.addSublayer(a)
            arcs.append(a)
        }
        // Fingers folded into the slot only show outside its opening
        let m = CAShapeLayer(), path = CGMutablePath()
        path.addLines(between: [(-16, -17), (24, -17), (24, 9), (400, 9), (400, 400), (-400, 400), (-400, 9), (-16, 9)].map { CGPoint(x: $0.0, y: $0.1) },
                      transform: .move(153, 260).turn(31))
        m.path = path
        clip = m
        apply(p: 0, tool: .stamp)
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    private func build(_ n: HandParts.Node, _ art: HandParts, into parent: CALayer) {
        let l = CALayer()
        l.anchorPoint = .zero
        if let a = n.at, a.count == 6 { l.setAffineTransform(CGAffineTransform(a: a[0], b: a[1], c: a[2], d: a[3], tx: a[4], ty: a[5])) }
        if let i = n.img, let b = n.box, b.count == 4 {
            l.contents = art.images[i]
            l.minificationFilter = .trilinear
            l.position = CGPoint(x: b[0], y: b[1])
            l.bounds = CGRect(x: 0, y: 0, width: b[2], height: b[3])
        }
        if let name = n.name { parts[name, default: []].append(l) }
        parent.addSublayer(l)
        for k in n.kids ?? [] { build(k, art, into: l) }
    }

    private func set(_ name: String, _ t: CGAffineTransform) { parts[name]?.forEach { $0.setAffineTransform(t) } }
    private func fade(_ name: String, _ o: Double) { parts[name]?.forEach { $0.opacity = Float(o); $0.isHidden = o <= 0 } }
    private static func color(_ rgb: Int) -> CGColor {
        CGColor(srgbRed: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255, alpha: 1)
    }

    /// The point of contact in the picture
    private static func contact(_ t: HandTool) -> CGPoint {
        switch t {
        case .fingers, .radar: return CGPoint(x: 93, y: 461)
        case .stamp: return CGPoint(x: 101, y: 468)
        case .hammer: return CGPoint(x: -24, y: 462)
        }
    }

    func show(_ q: Pose, scale: CGFloat, opacity: Double) {
        apply(p: q.p < 1 ? max(q.p, q.grip) : q.p, tool: q.tool, sweep: q.sweep)
        let out = ss(q.p - 3), hover = 20 * q.reach * (1 - q.press) * (1 - ss(q.p - 1)), a = Self.contact(.fingers), b = Self.contact(q.tool)
        let k = out * q.reach                                     // Changing tools next to the HUD must not make the hand jump
        position = CGPoint(x: q.tip.x + hover * 0.45, y: q.tip.y - hover)
        setAffineTransform(CGAffineTransform(rotationAngle: q.angle)
            .size(scale * (1 + 0.05 * q.press), scale * (1 - 0.06 * q.press))
            .move(-mix(a.x, b.x, k), -mix(a.y, b.y, k)))
        self.opacity = Float(opacity)
    }

    // Folded finger positions: [rotation, x, y]
    private static let stow = ["fl": (-1.7, 134.9, -121.1), "fr": (12.4, 11.6, -125.1)]
    private static let claw = ["fl": (11.5, -7.5, 102.0, 243.0), "fr": (-11.5, 11.5, 221.0, 311.0)]
    private static let middle: [[Double]] = [
        [0, 153, 260, 0, 0], [-0.43, 147.4, 268.9, 5.6, -8.9], [-1.13, 141.8, 277.9, 11.2, -17.9], [-1.9, 136.1, 286.7, 16.9, -26.7],
        [-2.38, 130, 295.3, 23, -35.3], [-2.48, 123.9, 303.9, 29.1, -43.9], [-1.97, 117.9, 312.7, 35.1, -52.7], [1.58, 112.2, 321.5, 40.8, -61.5],
        [6.47, 106.4, 330.3, 46.6, -70.3], [11.1, 102.5, 340, 50.5, -80], [17.29, 99.9, 350.2, 53.1, -90.2], [21.27, 97.4, 360.4, 55.6, -100.4],
        [22.98, 95.9, 370.9, 57.1, -110.9], [25.01, 94.7, 381.3, 58.3, -121.3], [25.83, 93.4, 391.8, 59.6, -131.8], [26.24, 92.3, 402.3, 60.7, -142.3],
        [26.65, 91.4, 412.8, 61.6, -152.8], [26.81, 90.4, 423.3, 62.6, -163.3], [26.81, 89.5, 433.8, 63.5, -173.8], [26.81, 88.5, 444.3, 64.5, -184.3],
        [26.81, 87.6, 454.8, 65.4, -194.8], [26.81, 86.6, 465.3, 66.4, -205.3], [26.81, 85.7, 475.8, 67.3, -215.8], [26.81, 84.7, 486.3, 68.3, -226.3],
        [26.81, 83.7, 496.9, 69.3, -236.9]]

    /// Poses the hand at p. Same formulas as the drawing (Tools/hand/pose.js), so change both together.
    func apply(p: Double, tool: HandTool, sweep: RadarSweep? = nil) {
        let c = cl(p), u = cl(p - 1), w = cl(p - 2), e = cl(p - 3), t = cl(p - 4)
        // Fingers
        for k in ["fl", "fr"] {
            let r = Self.claw[k]!, s = Self.stow[k]!, q = ss(u / 0.92)
            set(k, .move(s.1 * q, s.2 * q).turn(mix(mix(r.0, r.1, c), s.0, q), r.2, r.3))
            fade(k, u >= 1 ? 0 : 1)
        }
        let v = cl((u - 0.06) / 0.82) * Double(Self.middle.count - 1), i = min(Self.middle.count - 2, Int(v))
        let m = zip(Self.middle[i], Self.middle[i + 1]).map { mix($0, $1, v - Double(i)) }
        set("fm", .move(m[3], m[4]).turn(m[0], m[1], m[2]).turn(mix(4, -2.9, c) * (1 - ss(u * 5)), 150, 251))
        fade("fm", u >= 0.9 ? 0 : 1)
        let mc = parts["mc"]?.first
        if u > 0 { if mc?.mask == nil { mc?.mask = clip } } else { mc?.mask = nil }
        // The finger slots
        let o = min(ss(u / 0.12), ss((1 - u) / 0.12))
        fade("sx", u > 0 ? 0 : 1)
        fade("slot", u > 0 ? 1 : 0)
        fade("over", u > 0 ? 1 : 0)
        set("lid", .move(0, -17 * (1 - o)).size(1, max(0.01, o)))
        fade("lid", o > 0.02 ? 1 : 0)
        fade("slit", ss((u - 0.9) / 0.1))
        // The fingertip lid
        fade("whole", w > 0 ? 0 : 1)
        fade("split", w > 0 ? 1 : 0)
        for (k, a) in [("ll", -1.0), ("lr", 1.0)] {
            let dp = a * (6 * ss(w / 0.35) - 3 * ss((w - 0.35) / 0.65)), dq = -66 * ss((w - 0.12) / 0.88) + 3 * ss(w / 0.2)
            set(k, .move(0.857 * dp - 0.515 * dq, 0.515 * dp + 0.857 * dq))
            fade(k, w >= 1 ? 0 : 1)
        }
        fade("shade", e > 0 ? 1 : 0)
        fade("tool", tool == .stamp && e > 0 ? 1 : 0)
        fade("ham", tool == .hammer && e > 0 ? 1 : 0)
        fade("rad", tool == .radar && e > 0 ? 1 : 0)
        guard e > 0 else { return set("all", .identity) }
        switch tool {
        case .fingers: set("all", .identity)
        case .stamp: stamp(e, t)
        case .hammer: hammer(e, t)
        case .radar: radar(e, sweep ?? RadarSweep(t: t))
        }
    }

    /// Raise → hold → slam → press → lift
    private func stamp(_ e: Double, _ t: Double) {
        let hit = 0.4, s = t - hit, up = ss(t / 0.27), dn = pow(cl((t - 0.32) / 0.08), 2), back = ss((t - 0.56) / 0.36)
        let lift = t <= 0 ? ss(e) : t < hit ? mix(1, 2.9, up) * (1 - dn) : back
        let tilt = t < hit ? 9 * up * (1 - dn) : -5 * (1 - back)
        let press = s < 0 ? 0 : s < 0.12 ? 1 : 1 - ss((s - 0.12) / 0.1), k = 20 * press, sh = s < 0 ? 0 : exp(-s * 13) * sin(s * 95)
        set("all", .move(14 * lift - 0.515 * k + 3 * sh, -36 * lift + 0.857 * k + 5 * sh).turn(tilt, 100.9, 380.1))
        set("tool", .move(0, mix(-121, 78, ss(e)) - k))
        set("pad", CGAffineTransform.identity.turn(-31 * ss((e - 0.5) / 0.42) - (t > 0 ? tilt : 0))
            .move(0, 93).size(1 + 0.16 * press, 1 - 0.2 * press).move(0, -93))
    }

    /// Comes out folded → opens → raised and waiting → slam → raised again
    private func hammer(_ e: Double, _ t: Double) {
        let hit = 0.22, s = t - hit, out = ss(e / 0.36), un = ss((e - 0.32) / 0.2), up = ss((e - 0.34) / 0.4)
        let long = pop((e - 0.46) / 0.18), wide = pop((e - 0.54) / 0.2), fat = pop((e - 0.64) / 0.18), wing = pop((e - 0.74) / 0.26)
        let pre = ss(t / 0.1), lift = ss((t - 0.52) / 0.42), before = t < hit
        let arm = before ? pow(cl((t - 0.09) / 0.1), 2) : 1 - lift, whip = before ? pow(cl((t - 0.11) / 0.11), 3) : 1 - lift
        let x = before ? pre : 0
        let press = s < 0 ? 0 : s < 0.16 ? 1 : 1 - ss((s - 0.16) / 0.1), sh = s < 0 ? 0 : exp(-s * 8) * sin(s * 80)
        set("all", .move(5 * sh, 9 * sh + 15 * press).turn(mix(20 * up + 4 * x * (1 - arm), 0, arm), 400, 20))
        set("ham", .move(0, mix(-208, 60, out)))
        set("hdl", CGAffineTransform.identity.turn(mix(68 * up + 7 * x, 59, whip)))
        set("hin", .move(0, 34 * long))
        set("hhd", .move(0, 100 + 34 * long).turn(90 * (1 - un)).size(1.2, 1.2).move(77, 0).size(1 - 0.12 * press, 1 + 0.1 * press).move(-77, 0))
        set("hF", .move(18 * wide, 0))
        set("hK", .move(-9 * wide, 0))
        for (k, d) in [("bU", -23.0), ("bL", 23), ("sU", -20), ("sL", 20), ("kU", -15), ("kL", 15)] { set(k, .move(0, d * fat)) }
        set("wL", .move(48, 24).turn(-90 * wing))
        set("wU", .move(48, -24).turn(90 * wing))
        let fire = t > 0.07 && s < 0.03 ? ss((t - 0.07) / 0.06) : s < 0 ? 0 : cl(1 - (s - 0.03) / 0.06)
        fade("fire", fire > 0 ? 1 : 0)
        set("fire", .move(-64, 0).size(max(0.001, fire), 0.6 + 0.4 * fire).move(55, 0))
    }

    /// Comes out closed → opens → antenna up, then sweeps
    private func radar(_ e: Double, _ sweep: RadarSweep) {
        let up = ss((e - 0.36) / 0.45)
        set("all", .move(14 * up, -14 * up).turn(14 * up + sweep.angle * 0.1, 400, 20))
        set("rad", .move(0, mix(-152, 50, ss(e / 0.42))))
        set("rdh", CGAffineTransform.identity.turn(sweep.angle * 0.9))
        let shape = [pop((e - 0.4) / 0.34, 0.14), pop((e - 0.5) / 0.36, 0.14), pop((e - 0.74) / 0.26, 0.14)]
        if shape != dishShape, let d = parts["dish"]?.first {
            dishShape = shape
            d.sublayers?.forEach { $0.removeFromSuperlayer() }
            let l = CALayer(), box = CGRect(x: -130, y: -60, width: 260, height: 200)
            l.anchorPoint = .zero
            l.position = box.origin
            l.bounds = CGRect(origin: .zero, size: box.size)
            l.contents = Self.dish(shape[0], shape[1], shape[2], box: box)
            l.minificationFilter = .trilinear
            d.addSublayer(l)
        }
        fade("beam", sweep.beam)
        for (i, a) in arcs.enumerated() {
            let v = (sweep.wave + Double(i) / 3).truncatingRemainder(dividingBy: 1), path = CGMutablePath()
            path.addArc(center: CGPoint(x: 0, y: 122), radius: mix(26, 140, v), startAngle: .pi / 2 + 0.36, endAngle: .pi / 2 - 0.36, clockwise: true)
            a.path = path
            a.opacity = Float(sin(.pi * v))
        }
    }

    /// The radar dish: ten ribs that open like an umbrella. Only the angles change, never the length
    private static func dish(_ o1: Double, _ o2: Double, _ ext: Double, box: CGRect) -> CGImage? {
        let n = 10, tilt = 14 * Double.pi / 180, len = 46.0, q: CGFloat = 1.5
        guard let g = CGContext(data: nil, width: Int(box.width * q), height: Int(box.height * q), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        g.translateBy(x: 0, y: box.height * q)
        g.scaleBy(x: q, y: -q)
        g.translateBy(x: -box.minX, y: -box.minY)
        let t1 = mix(9, 66, o1) * .pi / 180, t2 = mix(-25, 40, o2) * .pi / 180
        let r1 = 23 + len * sin(t1), a1 = len * cos(t1), radius = [23, r1, r1 + len * sin(t2)], depth = [0, a1, a1 + len * cos(t2)]
        func pt(_ i: Int, _ k: Int) -> (p: CGPoint, z: Double) {
            let f = (Double(k) + 0.5) / Double(n) * 2 * .pi
            return (CGPoint(x: radius[i] * cos(f), y: depth[i] * cos(tilt) - radius[i] * sin(f) * sin(tilt)),
                    depth[i] * sin(tilt) + radius[i] * sin(f) * cos(tilt))
        }
        var panels: [(z: Double, out: Bool, path: CGPath, fill: Int)] = []
        for i in 0..<2 {
            for k in 0..<n {
                let c = [pt(i, k), pt(i, k + 1), pt(i + 1, k + 1), pt(i + 1, k)], path = CGMutablePath()
                path.addLines(between: c.map(\.p))
                path.closeSubpath()
                let area = (0..<4).reduce(0.0) { s, j in s + c[j].p.x * c[(j + 1) % 4].p.y - c[(j + 1) % 4].p.x * c[j].p.y }
                let m = cos(Double(k + 1) / Double(n) * 2 * .pi), side = m < -0.5 ? 0 : m > 0.5 ? 2 : 1, out = area < 0
                let fill = out ? [0xffe47a, 0xfcc51d, 0xcf870b][side] : i == 1 ? [0xd3cecf, 0xf6f3f1, 0xe6e1e0][side] : [0x8f898f, 0xa39da0, 0xb5afb0][side]
                panels.append((c.reduce(0) { $0 + $1.z }, out, path, fill))
            }
        }
        panels.sort { $0.z < $1.z }
        let ink = color(0x07080c)
        g.setLineJoin(.round)
        func paint(_ path: CGPath, fill: Int?, _ stroke: CGColor, _ width: CGFloat) {
            if let fill { g.addPath(path); g.setFillColor(color(fill)); g.fillPath() }
            g.addPath(path); g.setStrokeColor(stroke); g.setLineWidth(width); g.strokePath()
        }
        let all = CGMutablePath()
        panels.forEach { all.addPath($0.path) }
        paint(all, fill: 0x07080c, ink, 11)
        for s in panels where !s.out { paint(s.path, fill: s.fill, ink, 2.4) }
        let tip = mix(48, 96, ext), rods = CGMutablePath()
        for k in [2, 7, 9] { rods.move(to: pt(1, k).p); rods.addLine(to: CGPoint(x: 0, y: tip)) }
        rods.move(to: .zero); rods.addLine(to: CGPoint(x: 0, y: tip))
        g.setLineCap(.round)
        paint(rods, fill: nil, ink, 7)
        g.setLineCap(.butt)
        paint(rods, fill: nil, color(0x55637f), 2)
        func shape(_ p: [(Double, Double)]) -> CGPath {
            let m = CGMutablePath()
            m.addLines(between: p.map { CGPoint(x: $0.0, y: tip + $0.1) })
            m.closeSubpath()
            return m
        }
        paint(shape([(-10, -4), (0, -14), (10, -4), (10, 9), (0, 19), (-10, 9)]), fill: 0xd0472a, ink, 5)
        g.addPath(shape([(-6, -3), (0, -9), (0, 7), (-6, 7)])); g.setFillColor(color(0xff9b78)); g.fillPath()
        for s in panels where s.out { paint(s.path, fill: s.fill, ink, 2.4) }
        return g.makeImage()
    }
}
