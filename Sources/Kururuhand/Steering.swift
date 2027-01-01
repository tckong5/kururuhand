import CoreGraphics
import Foundation

/// “Slowest / Fastest” on the HUD (1–10). Every movement picks a random speed in between.
enum SpeedRange {
    static let minKey = "speedMin", maxKey = "speedMax"
    static let defaultMin = 2.0, defaultMax = 5.0
    static func points(_ level: Double) -> Double { 100 + (level - 1) * 3700 / 9 }      // 1 → 100 pt/s, 10 → 3800 pt/s
    static var current: ClosedRange<Double> {
        let d = UserDefaults.standard
        let lo = d.object(forKey: minKey) as? Double ?? defaultMin, hi = d.object(forKey: maxKey) as? Double ?? defaultMax
        return points(min(lo, hi))...points(max(lo, hi))
    }
}

/// Where each step of the hand goes. Normally a curve; when somebody pulls, it dodges, fakes and bursts so it is hard to predict.
/// Near the target it always goes straight, so detours never make a click less accurate.
struct Steering {
    /// Jumpy: dodges, fakes, pauses and bursts even when nobody pulls. 0 off, 1 now and then, 2 often, 3 wild
    static let jumpyKey = "jumpyLevel"
    var jumpy = 0
    static var jumpyNow: Int { min(3, max(0, UserDefaults.standard.integer(forKey: jumpyKey))) }
    /// Older settings only had on and off: on = 2
    static func moveJumpySetting(_ d: UserDefaults = .standard) {
        if d.object(forKey: jumpyKey) == nil { d.set(d.bool(forKey: "jumpy") ? 2 : 0, forKey: jumpyKey) }
    }
    /// Longest time to fool around per trip (seconds), then it goes and clicks
    private static let fun = 1.8
    private var spent = 0.0
    private var spin = 0.0             // Circling: radians per second
    private var wild = false           // Flying wild may go a little over “Fastest”
    var speeds: ClosedRange<Double> = SpeedRange.points(SpeedRange.defaultMin)...SpeedRange.points(SpeedRange.defaultMax)

    private var angle = 0.0            // Angle away from the straight line (radians)
    private var speed = 0.0            // Speed picked for this movement (pt/s)
    private var push = 1.0             // How much pull to add in a tug of war: fake = 0, charge = a lot
    private var left = 0.0             // Time left in this movement
    private var feinted = false
    private var wasFighting = false
    private(set) var fought = 0.0      // How long the tug of war has lasted. Longer = stronger

    /// Close enough? In a tug of war the cursor never settles, so very close counts, and pull() jumps to the exact centre before clicking.
    static func reached(_ dist: Double, fighting: Bool) -> Bool { dist < (fighting ? 30 : 2.5) }

    /// push = how far somebody pushed the cursor this time; strength = pull, 1–10
    mutating func next(from cur: CGPoint, to target: CGPoint, push pushed: CGVector, fighting: Bool,
                       strength: Double, dt: Double, bounds: CGRect,
                       using rng: inout some RandomNumberGenerator) -> CGPoint {
        let dx = target.x - cur.x, dy = target.y - cur.y, dist = hypot(dx, dy)
        guard dist > 0 else { return target }

        if fighting { fought += dt } else { fought = max(0, fought - dt * 2) }
        left -= dt
        if wild { spent += dt; angle += spin * dt }
        if left <= 0 || fighting != wasFighting {
            pick(fighting: fighting, dist: dist, side: pushed.dx * dy - pushed.dy * dx, using: &rng)
        }
        wasFighting = fighting

        // Normally just the picked speed. Pull is only added in a tug of war, growing from small, so its dodges are visible at first
        let power = fighting ? (150 + strength * 170) * (0.4 + 2.2 * min(fought / 3, 1)) * push : 0
        let ease = fighting ? 1 : max(0.3, min(1, dist / 60)) // Only slows down on arrival when nobody pulls
        let step = min(dist, min(speed + power, 6000) * dt * ease)

        // Straighter near the target, no detour at all in the last 40 pt
        let a = angle * min(1, max(0, (dist - 40) / 160))
        let ux = dx / dist, uy = dy / dist
        let p = CGPoint(x: cur.x + (ux * cos(a) - uy * sin(a)) * step, y: cur.y + (ux * sin(a) + uy * cos(a)) * step)
        // Keep off the screen edges (hot corners), unless the target is there
        let safe = bounds.insetBy(dx: 12, dy: 12)
        guard safe.contains(target), safe.contains(cur) else {
            return CGPoint(x: cur.x + ux * step, y: cur.y + uy * step)
        }
        return CGPoint(x: min(max(p.x, safe.minX), safe.maxX), y: min(max(p.y, safe.minY), safe.maxY))
    }

    /// A movement lasts long enough to be seen even when slow, but not too long
    private mutating func act(_ a: Double, speed s: Double, for distance: ClosedRange<Double>, push p: Double = 1,
                              using rng: inout some RandomNumberGenerator) {
        angle = a
        speed = s
        push = p
        spin = 0
        wild = false
        left = min(0.7, max(0.12, .random(in: distance, using: &rng) / s))
    }

    private mutating func pick(fighting: Bool, dist: Double, side: Double, using rng: inout some RandomNumberGenerator) {
        let coin = Bool.random(using: &rng) ? 1.0 : -1.0
        let any = Double.random(in: speeds, using: &rng), top = speeds.upperBound
        let fast = Double.random(in: (speeds.lowerBound + top) / 2...top, using: &rng)

        if feinted {                                          // Burst right after a fake
            feinted = false
            if fighting || jumpy > 0 {
                act(coin * .random(in: 0...0.3, using: &rng), speed: top, for: 120...240, push: 1.6, using: &rng)
                return
            }
        }
        let trick = Double.random(in: 0..<1, using: &rng)
        if fighting {
            switch trick {
            case ..<0.25 where dist > 140:                    // A fake: go along with the push for a moment
                feinted = true
                act(coin * .random(in: 2.0...2.6, using: &rng), speed: any, for: 60...110, push: 0, using: &rng)
            case ..<0.72:                                     // A dodge: usually to the side not being pushed
                let away = side == 0 || Double.random(in: 0..<1, using: &rng) < 0.3 ? coin : (side > 0 ? 1 : -1)
                act(away * .random(in: 0.7...1.25, using: &rng), speed: fast, for: 90...200, using: &rng)
            default:                                          // A sudden charge
                act(coin * .random(in: 0...0.3, using: &rng), speed: top, for: 100...220, push: 1.5, using: &rng)
            }
        } else if jumpy == 3, dist > 110, spent < Self.fun, trick < 0.92 {
            fly(trick / 0.92, dist: dist, coin: coin, top: top, using: &rng)
        } else if jumpy > 0, dist > 160, trick < (jumpy == 1 ? 0.22 : 0.45) {
            switch trick / (jumpy == 1 ? 0.22 : 0.45) {
            case ..<0.25:                                     // Pause and see whether you moved
                act(0, speed: any, for: 1...1, using: &rng)
                speed = 0
                left = .random(in: 0.2...0.45, using: &rng)
            case ..<0.55:                                     // A fake
                feinted = true
                act(coin * .random(in: 2.0...2.6, using: &rng), speed: any, for: 60...110, using: &rng)
            default:                                          // A dodge for no reason
                act(coin * .random(in: 1...1.35, using: &rng), speed: fast, for: 90...180, using: &rng)
            }
        } else {
            act(coin * .random(in: 0.25...0.95, using: &rng), speed: any, for: 100...260, using: &rng)
        }
    }

    /// Level 3: no pattern at all
    private mutating func fly(_ trick: Double, dist: Double, coin: Double, top: Double, using rng: inout some RandomNumberGenerator) {
        let s = top * .random(in: 0.9...1.6, using: &rng)
        switch trick {
        case ..<0.3:                                          // Circle once or one and a half times
            act(coin * .random(in: 0...0.8, using: &rng), speed: s, for: 1...1, using: &rng)
            left = .random(in: 0.3...0.55, using: &rng)
            spin = coin * 2 * .pi * .random(in: 1...1.5, using: &rng) / left
        case ..<0.6:                                          // Fly somewhere else
            act(.random(in: -.pi ... .pi, using: &rng), speed: s, for: 150...420, using: &rng)
            left = min(left, 0.4)
        case ..<0.82:                                         // Tremble
            act(coin * .random(in: 1.2...1.9, using: &rng), speed: s, for: 1...1, using: &rng)
            left = .random(in: 0.05...0.09, using: &rng)
        case ..<0.9:                                          // Freeze
            act(0, speed: s, for: 1...1, using: &rng)
            speed = 0
            left = .random(in: 0.12...0.3, using: &rng)
        default:                                              // Charge
            act(coin * .random(in: 0...0.4, using: &rng), speed: s, for: 120...260, using: &rng)
        }
        wild = true
    }
}
