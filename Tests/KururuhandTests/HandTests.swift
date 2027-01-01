import XCTest
import AppKit
@testable import Kururuhand

@MainActor
final class HandTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private func parts() throws -> HandParts { try XCTUnwrap(HandParts(folder: root.appendingPathComponent("Assets/Rig"))) }
    private var sheets: URL? { ProcessInfo.processInfo.environment["HAND_SHEETS"].map { URL(fileURLWithPath: $0) } }

    /// Draws a layer into a picture (origin top left)
    private func draw(_ l: CALayer, _ size: CGSize, _ scale: CGFloat = 1, back: CGColor? = nil) -> CGImage {
        let g = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        g.interpolationQuality = .high
        if let back { g.setFillColor(back); g.fill(CGRect(x: 0, y: 0, width: g.width, height: g.height)) }
        // Like the real window: a normal outer layer and a flipped inner one with the origin at the top left
        let base = CALayer()
        base.frame = CGRect(origin: .zero, size: size)
        l.isGeometryFlipped = true
        l.frame = base.bounds
        base.addSublayer(l)
        g.scaleBy(x: scale, y: scale)
        base.render(in: g)
        l.removeFromSuperlayer()
        return g.makeImage()!
    }
    private func save(_ i: CGImage, _ name: String) throws {
        guard let sheets else { return }
        try FileManager.default.createDirectory(at: sheets, withIntermediateDirectories: true)
        try NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: sheets.appendingPathComponent(name + ".png"))
    }
    private func bytes(_ i: CGImage, _ w: Int, _ h: Int) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: w * h * 4)
        b.withUnsafeMutableBytes {
            let g = CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            g.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return b
    }

    /// The hand in the app must look like the approved drawing
    func testMatchesDraft() throws {
        let hand = HandLayer(parts: try parts()), host = CALayer()
        host.frame = CGRect(x: 0, y: 0, width: 800, height: 660)
        hand.position = CGPoint(x: 300, y: 100)
        host.addSublayer(hand)
        let folder = root.appendingPathComponent("Tools/hand/ref")
        let refs = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "png" }
        XCTAssertGreaterThan(refs.count, 25)
        var report: [(String, Double)] = [], pairs: [(CGImage, CGImage)] = []
        for url in refs.sorted(by: { $0.path < $1.path }) {
            let name = url.deletingPathExtension().lastPathComponent, f = name.split(separator: "-")
            hand.apply(p: Double(f[0])!, tool: ["st": .stamp, "hm": .hammer, "rd": .radar][String(f[1])]!)
            let mine = draw(host, host.bounds.size), ref = try XCTUnwrap(ScreenReader.loadPNG(url))
            let a = bytes(mine, 800, 660), b = bytes(ref, 800, 660)
            var off = 0, solid = 0
            a.withUnsafeBufferPointer { a in b.withUnsafeBufferPointer { b in
                var i = 0
                while i < a.count {
                    if b[i + 3] > 20 || a[i + 3] > 20 {
                        solid += 1
                        if abs(Int(a[i]) - Int(b[i])) > 70 || abs(Int(a[i + 1]) - Int(b[i + 1])) > 70
                            || abs(Int(a[i + 2]) - Int(b[i + 2])) > 70 || abs(Int(a[i + 3]) - Int(b[i + 3])) > 70 { off += 1 }
                    }
                    i += 4
                }
            } }
            pairs.append((ref, mine))
            report.append((name, Double(off) / Double(solid)))
        }
        print(report.map { "\($0.0) \(String(format: "%.2f%%", $0.1 * 100))" }.joined(separator: "  "))
        // Drawing on top, app below
        if sheets != nil {
            for start in stride(from: 0, to: pairs.count, by: 8) {
                let g = CGContext(data: nil, width: 1600, height: 660, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                g.setFillColor(CGColor(red: 0.3, green: 0.35, blue: 0.47, alpha: 1)); g.fill(CGRect(x: 0, y: 0, width: 1600, height: 660))
                for (i, q) in pairs[start..<min(start + 8, pairs.count)].enumerated() {
                    g.draw(q.0, in: CGRect(x: i * 200, y: 330, width: 400, height: 330).insetBy(dx: 0, dy: 0))
                    g.draw(q.1, in: CGRect(x: i * 200, y: 0, width: 400, height: 330))
                }
                try save(g.makeImage()!, "pair-\(start / 8)")
            }
        }
        for (n, d) in report { XCTAssertLessThan(d, 0.02, n) }
    }

    func testToolTiming() {
        func run(_ m: inout ToolMotion, _ want: HandTool, until: (ToolMotion) -> Bool, hurry: Bool = false) -> Double {
            var t = 0.0
            repeat { m.step(1.0 / 120, want: want, hurry: hurry); t += 1.0 / 120 } while !until(m) && t < 5
            return t
        }
        var m = ToolMotion()
        XCTAssertLessThan(run(&m, .hammer) { $0.p == 4 }, 1.1)
        m.strike(.hammer)
        XCTAssertLessThan(run(&m, .fingers) { $0.hit }, 0.11)                  // Strikes right after the real click
        XCTAssertLessThan(run(&m, .fingers) { $0.p == 0 }, 1.4)
        XCTAssertLessThan(run(&m, .stamp) { $0.p == 4 }, 0.7)
        m.strike(.stamp)
        XCTAssertEqual(run(&m, .fingers) { $0.hit }, 0.28, accuracy: 0.02)     // The moment the comment is really pasted
        _ = run(&m, .radar) { $0.tool == .radar && $0.p == 4 }                 // One tool replaces another
        XCTAssertEqual(m.p, 4)
        m.strike(.hammer)                                                      // Has to strike before it is ready
        XCTAssertLessThan(run(&m, .fingers) { $0.hit }, 0.4)
        XCTAssertLessThan(run(&m, .fingers) { $0.p == 0 && !$0.striking }, 1.4)
    }

    /// A whole run: look for a button, click it, stamp the text, hammer Save
    func testWholeRun() throws {
        UserDefaults.standard.removeObject(forKey: HandSize.key)
        let o = HandOverlay(engine: Engine(), art: try parts(), hud: nil)
        o.root.frame = CGRect(x: 0, y: 0, width: 760, height: 560)
        let perch = CGPoint(x: 560, y: 330), new = CGPoint(x: 120, y: 90), box = CGPoint(x: 260, y: 380), sub = CGRect(x: 60, y: 452, width: 176, height: 58)
        var cur = CGPoint(x: 380, y: 250), n = 0, t = 0.0
        let gray = CGColor(gray: 0.93, alpha: 1)
        var shots: [CGImage] = []
        func go(_ s: Double, _ phase: Engine.Phase, _ tool: HandTool, to: CGPoint? = nil, aim: CGRect? = nil, every: Int = 14) {
            let from = cur, end = t + s, start = t
            while t < end - 1e-6 {
                t += 1.0 / 60; n += 1
                if let to { let q = min(1, (t - start) / s); cur = CGPoint(x: from.x + (to.x - from.x) * q, y: from.y + (to.y - from.y) * q) }
                o.tick(dt: 1.0 / 60, cursor: cur, perch: perch, phase: phase, fighting: false, manual: false, tool: tool, aim: aim)
                if n % every == 0, sheets != nil { shots.append(draw(o.root, CGSize(width: 760, height: 560), 0.5, back: gray)) }
            }
        }
        go(0.4, .acting, .radar)
        XCTAssertLessThan(o.motion.p, 1, "no radar within half a second")
        XCTAssertEqual(o.signed, 1, "the sign shows at once")
        go(1.8, .acting, .radar)
        XCTAssertEqual(o.motion.tool, .radar); XCTAssertEqual(o.motion.p, 4)
        go(0.5, .acting, .fingers, to: new)
        o.press(at: new, tool: .fingers)
        go(0.5, .acting, .fingers)
        XCTAssertEqual(o.motion.p, 0, "a finger clicks an ordinary button")
        go(0.8, .acting, .stamp, to: box)
        XCTAssertEqual(o.motion.tool, .stamp); XCTAssertEqual(o.motion.p, 4)
        o.press(at: box, tool: .stamp)
        go(0.9, .acting, .fingers, every: 5)
        go(1.6, .acting, .hammer, to: CGPoint(x: sub.midX, y: sub.midY), aim: sub, every: 10)
        XCTAssertEqual(o.motion.tool, .hammer); XCTAssertEqual(o.motion.p, 4, "the hammer stays out until it strikes")
        o.press(at: cur, tool: .hammer)
        go(1.8, .acting, .fingers, every: 5)
        XCTAssertEqual(o.motion.p, 0)
        go(0.2, .asking, .fingers)
        XCTAssertEqual(o.signed, 0, "your turn: no sign")
        go(0.6, .idle, .fingers)
        for (k, start) in stride(from: 0, to: shots.count, by: 16).enumerated() {
            let part = shots[start..<min(start + 16, shots.count)], g = CGContext(data: nil, width: 1520, height: 1120, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            for (i, s) in part.enumerated() { g.draw(s, in: CGRect(x: i % 4 * 380 + 2, y: 1120 - (i / 4 + 1) * 280 + 2, width: 376, height: 276)) }
            try save(g.makeImage()!, "run-\(k)")
        }
    }

    /// Draws every page of the HUD and checks that it fits a 13-inch Mac. HAND_SHEETS=folder saves the pictures
    func testHUDScreens() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let engine = Engine(store: MoveStore(dir: dir)), home = HomeHandView(art: try parts()), panel = makeHUD(engine: engine, home: home)
        func snap(_ name: String) async throws {
            try await Task.sleep(nanoseconds: 200_000_000)
            panel.contentView?.layoutSubtreeIfNeeded()
            home.tick(dt: 0.01, cursor: CGPoint(x: -500, y: 300), motion: ToolMotion(), grip: 0, shown: !engine.phase.handWorks, jumpy: 0, still: true)
            let v = try XCTUnwrap(panel.contentView), size = v.fittingSize
            XCTAssertLessThan(size.height, 700, name); XCTAssertEqual(size.width, 340, name)
            guard sheets != nil else { return }
            panel.setContentSize(size)
            v.layoutSubtreeIfNeeded()
            CATransaction.flush()
            let g = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            g.translateBy(x: 0, y: size.height * 2)
            g.scaleBy(x: 2, y: -2)
            v.layer?.render(in: g)
            try save(g.makeImage()!, "hud-" + name)
        }
        func said(_ a: String, _ b: String) -> Move.Step { LineTests.type(L(a, b)) }
        try await snap("1-empty")
        let add = Move.Step(.click, text: L("New", "新增")), keep = Move.Step(.click, text: L("Save", "儲存"))
        engine.phase = .teaching
        try await snap("2a-teach")
        engine.taught = [add, said("Sold 25", "售出 25 件")]
        try await snap("2b-teach")
        for (i, t) in [said("Sold 25", "售出 25 件"), said("Returned 3", "退貨 3 件"), said("Restocked 9", "入貨 9 件")].enumerated() {
            var m = Move(); m.steps = [add, t, keep]
            engine.phase = .teaching; engine.learned(m, [:])
            if i == 0 { try await snap("3-learned") }
            if i == 1 { engine.draft?.number = "1"; try await snap("3b-used"); engine.draft?.number = "2" }
            engine.saveDraft()
        }
        var m = Move(); m.steps = [.init(.click, text: L("Check in", "簽到"))]
        engine.phase = .teaching; engine.learned(m, [:]); engine.saveDraft()
        try await snap("4a-saved")
        engine.headline = nil
        try await snap("4-line")
        engine.numberInput = "1 28 2 5 1 41 3 17"
        try await snap("5-typed")
        engine.numberInput = "1 28 2"; try await snap("5b-missing")
        engine.numberInput = "1 28 9"; try await snap("5c-unknown")
        engine.numberInput = "1 28 2 5 1 41 3 17"
        engine.jobs = Line.read(engine.numberInput, engine.store.moves).jobs; engine.jobIndex = 1; engine.status = add.title
        UserDefaults.standard.setVolatileDomain([HandSize.key: "off"], forName: UserDefaults.argumentDomain)      // No soft hand in the picture
        engine.phase = .acting
        try await snap("6-acting")
        engine.manual = true; try await snap("6b-manual"); engine.manual = false
        engine.prompt = .stuck(MoveError.notFound(add.title).localizedDescription); engine.status = MoveError.notFound(add.title).localizedDescription; engine.numberInput = ""
        engine.phase = .asking
        try await snap("7-stuck")
        engine.prompt = nil; engine.jobs = []; engine.jobIndex = 0; engine.phase = .idle
        UserDefaults.standard.setVolatileDomain([:], forName: UserDefaults.argumentDomain)
        for (n, k) in [("main", Desk.Menu.main), ("hand", .hand), ("keys", .keys)] { engine.desk.menu = k; try await snap("8-menu-" + n) }
        engine.desk.startEdit()
        try await snap("9-edit")
        engine.desk.open(engine.store.moves[0]); engine.desk.opened = engine.store.moves[0].steps[1].id
        try await snap("9b-steps")
    }

    /// Every time the yellow button is used, by click or by key, the soft hand is seen pressing it
    func testSoftHandPressesYellow() async throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let shot = MoveTests().screen([])
        ScreenReader.fake = { shot }
        defer { ScreenReader.fake = nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let engine = Engine(mouse: FakeMouse(), store: MoveStore(dir: dir)), home = HomeHandView(art: try parts()), panel = makeHUD(engine: engine, home: home)
        func settle(_ s: Double) async throws { try await Task.sleep(nanoseconds: UInt64(s * 1e9)); panel.contentView?.layoutSubtreeIfNeeded() }
        func check(_ name: String, _ act: () -> Void) async throws {
            try await settle(0.9)
            XCTAssertEqual(engine.yellow?.name, name); XCTAssertFalse(home.poking, name)
            let at = engine.yellow?.rect
            act()
            try await settle(0.13)
            XCTAssertTrue(home.poking, name); XCTAssertEqual(engine.pressed?.rect, at, name)
            if sheets != nil, let v = panel.contentView {
                let z = v.fittingSize, g = CGContext(data: nil, width: Int(z.width * 2), height: Int(z.height * 2), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                panel.setContentSize(z); v.layoutSubtreeIfNeeded(); CATransaction.flush()
                g.translateBy(x: 0, y: z.height * 2); g.scaleBy(x: 2, y: -2)
                (v.layer?.presentation() ?? v.layer)?.render(in: g)
                try save(g.makeImage()!, "press-" + name)
            }
        }
        var m = LineTests.move(1, "Sold", "Sold 25")
        for i in m.steps.indices { m.steps[i].patience = 1 }
        engine.phase = .teaching; engine.learned(m, [:])
        try await check("Save") { engine.saveDraft() }
        try await settle(0.5)
        engine.submit()
        XCTAssertNil(engine.pressed, "nothing typed, nothing pressed")
        engine.numberInput = "1 28"
        try await check("Start") { engine.submit() }
        for _ in 0..<100 where engine.phase != .asking { try await settle(0.05) }
        try await check("Try again") { engine.submit() }
        engine.stop()
    }

    /// The label never covers the HUD and stays on screen
    func testSignPlace() {
        let size = CGSize(width: 1512, height: 982)
        XCTAssertEqual(WorkSign.place(200, size, nil, 33), CGRect(x: 1292, y: 45, width: 200, height: 34))
        for hud in [CGRect(x: 1152, y: 40, width: 340, height: 300), CGRect(x: 1172, y: 0, width: 340, height: 300), CGRect(x: 100, y: 30, width: 1400, height: 60)] {
            let r = WorkSign.place(200, size, hud, 33)
            XCTAssertFalse(r.intersects(hud)); XCTAssertTrue(CGRect(origin: .zero, size: size).contains(r))
        }
        XCTAssertFalse(WorkSign.place(200, size, CGRect(x: 1152, y: 95, width: 340, height: 300), 33).minX < 1292, "the usual place of the HUD leaves room above it")
    }

    /// Every frame must be drawn quickly, so the hand is not slowed down
    func testFrameCost() throws {
        let o = HandOverlay(engine: Engine(), art: try parts(), hud: nil)
        o.root.frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let start = CACurrentMediaTime(), n = 600
        for i in 0..<n {
            let tool = [HandTool.radar, .stamp, .hammer][i / 200]
            o.tick(dt: 1.0 / 120, cursor: CGPoint(x: 300 + i, y: 400), perch: .zero, phase: .acting, fighting: false, manual: false, tool: tool)
        }
        let ms = (CACurrentMediaTime() - start) / Double(n) * 1000
        print("frame cost \(ms) ms")
        XCTAssertLessThan(ms, 3)
    }

    func testButtonFrame() throws {
        func shot(_ fill: CGColor, border: Bool = false, solid: Bool = true) -> ScreenShot {
            let g = CGContext(data: nil, width: 1600, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            g.setFillColor(.white); g.fill(CGRect(x: 0, y: 0, width: 1600, height: 800))
            let r = CGRect(x: 400, y: 300, width: 300, height: 80), p = CGPath(roundedRect: r, cornerWidth: 16, cornerHeight: 16, transform: nil)
            if solid { g.addPath(p); g.setFillColor(fill); g.fillPath() }
            if border { g.addPath(p); g.setStrokeColor(.black); g.setLineWidth(4); g.strokePath() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: false)
            ("Save changes" as NSString).draw(at: CGPoint(x: 460, y: 322), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 28), .foregroundColor: solid && !border ? NSColor.white : .black])
            return ScreenShot(image: g.makeImage()!, bounds: CGRect(x: 0, y: 0, width: 800, height: 400))
        }
        let want = CGRect(x: 200, y: 210, width: 150, height: 40), mid = CGPoint(x: 275, y: 230)
        for s in [shot(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1)), shot(.white, border: true)] {
            let r = try XCTUnwrap(ScreenReader.buttonFrame(at: mid, in: s))
            XCTAssertEqual(r.midX, want.midX, accuracy: 2); XCTAssertEqual(r.midY, want.midY, accuracy: 2)
            XCTAssertEqual(r.width, want.width, accuracy: 4); XCTAssertEqual(r.height, want.height, accuracy: 4)
        }
        XCTAssertNil(ScreenReader.buttonFrame(at: mid, in: shot(.white, solid: false)), "text only, no border")
    }
}
