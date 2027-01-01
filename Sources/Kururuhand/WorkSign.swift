import AppKit
import QuartzCore

/// Shows that the app has the cursor right now: a yellow glow on all four edges, a label at the top right and a name beside the cursor.
/// Everything goes away the moment it is your turn. Only a drawing; clicks go straight through.
final class WorkSign: CALayer {
    private let edge = CAShapeLayer(), glow = CALayer(), pill = CALayer(), dot = CALayer(), badge = CALayer()
    private let sides = (0..<4).map { _ in CAGradientLayer() }
    private let pillWidth: CGFloat
    private static let gold = CGColor(srgbRed: 1, green: 0.788, blue: 0.086, alpha: 1)
    private static let night = CGColor(srgbRed: 0.11, green: 0.133, blue: 0.2, alpha: 1)

    override init() {
        func text(_ s: String, _ size: CGFloat, _ color: CGColor, _ weight: NSFont.Weight) -> CATextLayer {
            let t = CATextLayer(), f = NSFont.systemFont(ofSize: size, weight: weight)
            t.string = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: NSColor(cgColor: color) ?? .white])
            t.bounds.size = NSAttributedString(string: s, attributes: [.font: f]).size()
            t.contentsScale = 2
            return t
        }
        let white = CGColor(srgbRed: 0.933, green: 0.945, blue: 0.969, alpha: 1), dim = CGColor(srgbRed: 0.64, green: 0.68, blue: 0.76, alpha: 1)
        let says = text(L("kururu is working", "kururu 操作中"), 14, white, .semibold), esc = text("Esc", 11, white, .semibold), stop = text(L("stop", "停止"), 13, dim, .regular)
        let who = text("kururu", 13, CGColor(srgbRed: 0.137, green: 0.094, blue: 0, alpha: 1), .semibold)
        pillWidth = 34 + says.bounds.width + 14 + esc.bounds.width + 14 + 6 + stop.bounds.width + 16
        super.init()
        for (i, g) in sides.enumerated() {
            g.colors = [Self.gold.copy(alpha: 0.55)!, Self.gold.copy(alpha: 0)!]
            (g.startPoint, g.endPoint) = [(CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1)), (CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0)),
                                          (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)), (CGPoint(x: 1, y: 0.5), CGPoint(x: 0, y: 0.5))][i]
            glow.addSublayer(g)
        }
        edge.fillColor = nil
        edge.strokeColor = Self.gold
        edge.lineWidth = 8                           // Half of it is off screen
        pill.backgroundColor = Self.night
        pill.cornerRadius = 17
        pill.borderWidth = 1
        pill.borderColor = CGColor(gray: 1, alpha: 0.12)
        pill.bounds = CGRect(x: 0, y: 0, width: pillWidth, height: 34)
        dot.backgroundColor = Self.gold
        dot.cornerRadius = 5
        dot.frame = CGRect(x: 15, y: 12, width: 10, height: 10)
        let cap = CALayer()
        cap.backgroundColor = CGColor(gray: 1, alpha: 0.12)
        cap.cornerRadius = 5
        var x: CGFloat = 34
        says.frame.origin = CGPoint(x: x, y: 17 - says.bounds.height / 2); x += says.bounds.width + 14
        cap.frame = CGRect(x: x, y: 7.5, width: esc.bounds.width + 14, height: 19)
        esc.frame.origin = CGPoint(x: x + 7, y: 17 - esc.bounds.height / 2); x += cap.frame.width + 6
        stop.frame.origin = CGPoint(x: x, y: 17 - stop.bounds.height / 2)
        for l in [dot, says, cap, esc, stop] { pill.addSublayer(l) }
        badge.backgroundColor = Self.gold
        badge.cornerRadius = 7
        badge.bounds = CGRect(x: 0, y: 0, width: who.bounds.width + 18, height: 24)
        who.frame.origin = CGPoint(x: 9, y: 12 - who.bounds.height / 2)
        badge.addSublayer(who)
        for l in [pill, badge] { l.shadowOpacity = 0.35; l.shadowRadius = 5; l.shadowOffset = CGSize(width: 0, height: 2) }
        for l in [glow, edge, pill, badge] { addSublayer(l) }
        isHidden = true
    }
    override init(layer: Any) { pillWidth = (layer as? WorkSign)?.pillWidth ?? 0; super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    /// hud: the HUD in the same coordinates, which the label must not cover. top: height of the menu bar
    func show(_ size: CGSize, cursor: CGPoint, hud: CGRect?, top: CGFloat, opacity: Double) {
        isHidden = opacity <= 0
        guard !isHidden else { return }
        self.opacity = Float(opacity)
        if edge.bounds.size != size {
            let b = CGRect(origin: .zero, size: size), w: CGFloat = 26
            edge.frame = b
            edge.path = CGPath(rect: b, transform: nil)
            glow.frame = b
            sides[0].frame = CGRect(x: 0, y: 0, width: size.width, height: w)
            sides[1].frame = CGRect(x: 0, y: size.height - w, width: size.width, height: w)
            sides[2].frame = CGRect(x: 0, y: 0, width: w, height: size.height)
            sides[3].frame = CGRect(x: size.width - w, y: 0, width: w, height: size.height)
        }
        pill.frame = Self.place(pillWidth, size, hud, top)
        // Below right of the cursor, or on the other side near the edge of the screen
        let w = badge.bounds.width, h = badge.bounds.height
        badge.frame.origin = CGPoint(x: cursor.x + 18 + w < size.width - 6 ? cursor.x + 18 : cursor.x - 12 - w, y: cursor.y + 20 + h < size.height - 6 ? cursor.y + 20 : cursor.y - 14 - h)
    }
    /// Top right; left of the HUD when that is there
    static func place(_ width: CGFloat, _ size: CGSize, _ hud: CGRect?, _ top: CGFloat) -> CGRect {
        var r = CGRect(x: size.width - width - 20, y: top + 12, width: width, height: 34)
        if let hud, hud.insetBy(dx: -10, dy: -10).intersects(r) { r.origin.x = hud.minX - 12 - width }
        if r.minX < 12 { r.origin = CGPoint(x: 20, y: size.height - 54) }
        return r
    }
}
