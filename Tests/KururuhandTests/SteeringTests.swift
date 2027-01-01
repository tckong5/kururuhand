import CoreGraphics
import XCTest
@testable import Kururuhand

/// Simulates somebody pulling the cursor, to see whether the hand gets there and whether its path can be predicted. Never moves the real cursor.
final class SteeringTests: XCTestCase {
    struct Seeded: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 {
            s &+= 0x9E3779B97F4A7C15
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let from = CGPoint(x: 1200, y: 800), to = CGPoint(x: 300, y: 250)

    /// pull = how many pt per second the person pulls the other way. Returns the time (nil = not there after 40 s) and the path
    func run(_ seed: UInt64, strength: Double, pull: Double, to target: CGPoint? = nil, jumpy: Int = 0,
             levels: (Double, Double) = (2, 5)) -> (time: Double?, path: [CGPoint]) {
        let goal = target ?? to, dt = 0.009
        var rng = Seeded(s: seed), steering = Steering(), cur = from, path = [from], push = CGVector.zero, near = 0
        steering.jumpy = jumpy
        steering.speeds = SpeedRange.points(levels.0)...SpeedRange.points(levels.1)
        for i in 0..<Int(40 / dt) {
            let d = hypot(goal.x - cur.x, goal.y - cur.y)
            near = Steering.reached(d, fighting: pull > 0 && i > 10) ? near + 1 : 0
            if near == 4 { return (Double(i) * dt, path) }
            var n = steering.next(from: cur, to: goal, push: push, fighting: pull > 0 && i > 10, strength: strength,
                                  dt: dt, bounds: screen, using: &rng)
            if pull > 0 {
                push = CGVector(dx: -(goal.x - cur.x) / d * pull * dt, dy: -(goal.y - cur.y) / d * pull * dt)
                n = CGPoint(x: min(max(n.x + push.dx, 0), screen.maxX), y: min(max(n.y + push.dy, 0), screen.maxY))
            }
            cur = n
            path.append(n)
        }
        return (nil, path)
    }

    func offLine(_ p: CGPoint) -> Double {
        let dx = to.x - from.x, dy = to.y - from.y
        return ((p.x - from.x) * dy - (p.y - from.y) * dx) / hypot(dx, dy)
    }

    func testAlwaysArrivesWhenLeftAlone() {
        for seed in 0..<200 as Range<UInt64> {
            for levels in [(1.0, 1.0), (2, 5), (10, 10)] {
                let slowest = hypot(to.x - from.x, to.y - from.y) / SpeedRange.points(levels.0)
                let t = run(seed, strength: 5, pull: 0, levels: levels).time
                XCTAssertNotNil(t)
                XCTAssertLessThan(t ?? 99, slowest * 2 + 1.5)
            }
        }
    }

    func testReachesTargetsAtTheEdge() {
        for p in [CGPoint(x: 3, y: 3), CGPoint(x: 1509, y: 500), CGPoint(x: 700, y: 979)] {
            for seed in 0..<40 as Range<UInt64> { XCTAssertNotNil(run(seed, strength: 5, pull: 0, to: p).time) }
        }
    }

    func testPathsDiffer() {
        let widest = (0..<200 as Range<UInt64>).map { seed in
            run(seed, strength: 5, pull: 0).path.map(offLine).max { abs($0) < abs($1) }!
        }
        XCTAssertGreaterThan(widest.filter { $0 > 25 }.count, 50)      // Sometimes detours left, sometimes right
        XCTAssertGreaterThan(widest.filter { $0 < -25 }.count, 50)
    }

    /// Jumpy: turns back even when nobody pulls, but always arrives and does not waste much time
    func testJumpyDodgesButStillArrives() {
        var dodged = 0
        for seed in 0..<200 as Range<UInt64> {
            let r = run(seed, strength: 5, pull: 0, jumpy: 2)
            XCTAssertNotNil(r.time)
            XCTAssertLessThan(r.time ?? 99, 9)
            let d = r.path.map { hypot(to.x - $0.x, to.y - $0.y) }
            if zip(d, d.dropFirst()).contains(where: { $1 > $0 + 1 }) { dodged += 1 }
            XCTAssertNotNil(run(seed, strength: 10, pull: 2200, jumpy: 2).time)
        }
        XCTAssertGreaterThan(dodged, 40)
    }

    /// Higher levels take longer detours; even at level 3 it arrives, stays off the screen edges and does not take too long
    func testLevelsGetWilder() {
        func extra(_ level: Int) -> Double {
            (0..<200 as Range<UInt64>).map { seed in
                let p = run(seed, strength: 5, pull: 0, jumpy: level).path
                return zip(p, p.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }.reduce(0, +)
            }.reduce(0, +) / 200 / hypot(to.x - from.x, to.y - from.y)
        }
        let all = (0...3).map(extra)
        print("length of the path", all)
        XCTAssertEqual(all, all.sorted()); XCTAssertGreaterThan(all[3], all[2] * 1.3)
        var longest = 0.0
        for seed in 0..<300 as Range<UInt64> {
            for (lo, hi) in [(1.0, 10.0), (2, 5), (10, 10)] {
                let calm = run(seed, strength: 5, pull: 0, levels: (lo, hi)).time ?? 99, r = run(seed, strength: 5, pull: 0, jumpy: 3, levels: (lo, hi))
                XCTAssertNotNil(r.time); XCTAssertLessThan(r.time ?? 99, 14)
                longest = max(longest, (r.time ?? 99) - calm)
                XCTAssertTrue(r.path.allSatisfy { screen.insetBy(dx: 11, dy: 11).contains($0) })
                XCTAssertLessThan(hypot(r.path.last!.x - to.x, r.path.last!.y - to.y), 2.5)
            }
            XCTAssertNotNil(run(seed, strength: 10, pull: 2200, jumpy: 3).time)
        }
        print("slower by at most", longest)
    }

    func testOldSwitchBecomesLevel() {
        for (old, level) in [(nil, 0), (false, 0), (true, 2)] as [(Bool?, Int)] {
            let name = "test-" + UUID().uuidString, d = UserDefaults(suiteName: name)!
            defer { d.removePersistentDomain(forName: name) }
            if let old { d.set(old, forKey: "jumpy") }
            Steering.moveJumpySetting(d)
            XCTAssertEqual(d.integer(forKey: Steering.jumpyKey), level)
        }
    }

    func testScale() { XCTAssertEqual(SpeedRange.points(1), 100); XCTAssertEqual(SpeedRange.points(10), 3800, accuracy: 0.01) }

    /// When nobody pulls, no step is faster than “Fastest”
    func testNeverFasterThanTheRange() {
        for seed in 0..<100 as Range<UInt64> {
            let path = run(seed, strength: 10, pull: 0, jumpy: 2, levels: (2, 4)).path
            let top = zip(path, path.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) / 0.009 }.max()!
            XCTAssertLessThanOrEqual(top, SpeedRange.points(4) + 1)
        }
    }

    /// Going straight, as older versions did: pulling faster than 1850 pt/s meant it never arrived
    func testBeatsSteadyOppositePull() {
        let times = (0..<200 as Range<UInt64>).map { run($0, strength: 10, pull: 2200).time }
        XCTAssertFalse(times.contains { $0 == nil })
        XCTAssertLessThan(times.compactMap { $0 }.max() ?? 99, 6)
    }
}
