import AppKit
import XCTest
@testable import Kururuhand

/// A pretend shop log: New opens a form, Save adds a line. Never moves the real cursor, touches the clipboard or opens a page.
@MainActor final class FakePage {
    enum View { case list, form }
    var view = View.list, entries: [String] = [], text = "", focused = false
    var clicks: [String] = [], broken = false, deafBox = false, slow = 0, saveName = "Save", moved = CGPoint.zero
    private var wait = 0
    private var spots: [(String, CGRect)] = []

    func shot() -> ScreenShot {
        if wait > 0 { wait -= 1 }
        let size = CGSize(width: 1000, height: 640)
        let g = CGContext(data: nil, width: 2000, height: 1280, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        g.translateBy(x: 0, y: 1280); g.scaleBy(x: 2, y: -2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSColor.white.setFill(); CGRect(origin: .zero, size: size).fill()
        spots = []
        func write(_ s: String, _ x: CGFloat, _ y: CGFloat, _ c: NSColor = .black) {
            NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 18, weight: .medium), .foregroundColor: c]).draw(at: CGPoint(x: x, y: y))
        }
        func button(_ s: String, _ x: CGFloat, _ y: CGFloat) {
            let r = CGRect(x: x + moved.x, y: y + moved.y, width: 130, height: 40)
            NSColor(srgbRed: 0.12, green: 0.35, blue: 0.75, alpha: 1).setFill(); NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
            write(s, r.minX + 40, r.minY + 9, .white); spots.append((s, r))
        }
        write("Shop log", 40, 30)
        if wait == 0 {
            switch view {
            case .list:
                if !broken { button("New", 500, 90) }
                for (i, e) in entries.enumerated() { write(e, 60, 170 + CGFloat(i) * 36) }
            case .form:
                let box = CGRect(x: 60, y: 150, width: 560, height: 120)
                NSColor.gray.setStroke(); NSBezierPath(rect: box).stroke(); spots.append(("box", box))
                write(text, 76, 164)
                button(saveName, 490, 300)
            }
        }
        return ScreenShot(image: g.makeImage()!, bounds: CGRect(origin: .zero, size: size))
    }
    func click(_ p: CGPoint) {
        let id = spots.first { $0.1.contains(p) }?.0 ?? "miss"
        clicks.append(id)
        switch id {
        case "New": view = .form; text = ""; focused = !deafBox; wait = slow
        case "box": focused = true
        case saveName: entries.append(text); view = .list; focused = false; wait = slow
        default: break
        }
    }
    func paste(_ s: String) { if view == .form, focused, wait == 0 { text += s } }
}

final class FakeMouse: Mouse {
    var at = CGPoint(x: 900, y: 600), page: FakePage?, keys: [String] = []
    override var location: CGPoint { at }
    override func move(to p: CGPoint) { at = p }
    override func click(at p: CGPoint, count: Int64) async { at = p; await page?.click(p) }
    override func paste(_ text: String) async { await page?.paste(text) }
    override func press(_ key: Move.Key) { keys.append(key.name) }
    override func scroll(lines: Int32) {}
}

@MainActor class DryRun: XCTestCase {
    var page: FakePage!, engine: Engine!, mouse: FakeMouse!, dir: URL!

    override func setUp() async throws {
        UserDefaults.standard.setVolatileDomain(["speedMin": 10, "speedMax": 10, Steering.jumpyKey: 0], forName: UserDefaults.argumentDomain)
        mouse = FakeMouse(); page = FakePage(); mouse.page = page
        let p = page!
        ScreenReader.fake = { p.shot() }
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        engine = Engine(mouse: mouse, store: MoveStore(dir: dir))
    }
    override func tearDown() async throws {
        engine.stop()
        ScreenReader.fake = nil
        UserDefaults.standard.setVolatileDomain([:], forName: UserDefaults.argumentDomain)
        try? FileManager.default.removeItem(at: dir)
    }
    func wait(_ what: String, _ ok: @escaping @MainActor () -> Bool) async throws {
        for _ in 0..<1200 { if ok() { return }; try await Task.sleep(nanoseconds: 50_000_000) }
        XCTFail("never happened: \(what). \(engine.phase) \(engine.status) \(page.clicks)")
        throw CancellationError()
    }
    /// Learns the steps from the pictures, the way Teacher does, then saves it on the “Learned” page
    func teach(_ text: String, number: String? = nil, name: String? = nil) throws {
        func click(_ p: CGPoint) throws -> (Move.Step, [String: CGImage]) {
            let s = page.shot(), words = try ScreenReader.ocr(s).flatMap { MoveFinder.words(in: $0, shot: s) }
            var (step, icon, context) = MoveFinder.learn(click: p, words: words, shot: s, clean: s)
            step.icon = "\(step.id)-icon.png"; step.context = "\(step.id)-context.png"
            page.click(p)
            return (step, [step.icon!: icon!, step.context!: context!])
        }
        let a = try click(CGPoint(x: 565, y: 110)), t = LineTests.type(text)
        page.paste(text)
        let b = try click(CGPoint(x: 555, y: 320))
        var m = Move(); m.steps = [a.0, t, b.0]; for i in m.steps.indices { m.steps[i].patience = 6 }
        engine.startTeachingForTest()
        engine.learned(m, a.1.merging(b.1) { x, _ in x })
        XCTAssertEqual(engine.phase, .learned)
        if let number { engine.draft?.number = number }
        if let name { engine.draft?.name = name }
        engine.saveDraft()
        page.entries = []; page.clicks = []
    }
    func enter(_ s: String) { engine.numberInput = s; engine.submit() }
    func end() async throws -> Engine.Headline? { try await wait("the end") { self.engine.phase == .idle }; return engine.headline }
}

@MainActor final class DryRunLineTests: DryRun {
    /// Teach two things, then four items in one line
    func testTeachThenOneLine() async throws {
        try teach("Sold 25 items")
        XCTAssertEqual(engine.store.moves.first?.name, "Sold"); XCTAssertEqual(engine.store.moves.first?.number, 1)
        try teach("Returned 3 items")
        XCTAssertEqual(engine.store.moves.map(\.number), [1, 2])
        page.moved = CGPoint(x: -120, y: 60); page.slow = 2             // The buttons moved and the page is slow
        enter("1 28 2 5 1 41")
        XCTAssertEqual(engine.phase, .acting); XCTAssertEqual(engine.jobs.count, 3)
        let done = try await end()
        XCTAssertEqual(page.entries, ["Sold 28 items", "Returned 5 items", "Sold 41 items"])
        XCTAssertEqual(page.clicks, ["New", "Save", "New", "Save", "New", "Save"], "every button once")
        XCTAssertEqual(done?.title, "Done"); XCTAssertEqual(engine.numberInput, "")
    }
    func testEnterDoesNothingUntilItIsRight() throws {
        try teach("Sold 25 items")
        for s in ["", "1", "1 x", "2 5", "1 28 7"] { enter(s); XCTAssertEqual(engine.phase, .idle, s) }
        XCTAssertEqual(page.clicks, [])
    }
}

@MainActor final class DryRunStopTests: DryRun {
    /// Stuck on the second item: it waits there, and the third is never started
    func testStuckStopsThere() async throws {
        try teach("Sold 25 items")
        for i in 0..<3 { var m = engine.store.moves[0]; m.steps[i].patience = 1.5; try engine.store.save(m) }
        let p = page!
        ScreenReader.fake = { p.broken = p.entries.count == 1; return p.shot() }
        enter("1 28 1 5 1 41")
        try await wait("stuck") { self.engine.phase == .asking }
        guard case .stuck = engine.prompt else { return XCTFail() }
        XCTAssertEqual(engine.jobIndex, 1); XCTAssertEqual(page.entries, ["Sold 28 items"])
        engine.stop()
        XCTAssertEqual(engine.headline?.sub, "1 of 3 done")
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(page.entries, ["Sold 28 items"])
    }
    func testEscStopsAtOnce() async throws {
        try teach("Sold 25 items")
        enter("1 28 1 5")
        try await wait("first click") { !self.page.clicks.isEmpty }
        engine.stop()
        let n = page.clicks.count
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertEqual(page.clicks.count, n); XCTAssertEqual(page.entries, []); XCTAssertEqual(page.text, "")
    }
    /// The text went nowhere: it must not press Save on an empty form
    func testTextThatDoesNotAppear() async throws {
        try teach("Sold 25 items")
        page.deafBox = true
        enter("1 28")
        try await wait("stuck") { self.engine.phase == .asking }
        XCTAssertEqual(page.clicks, ["New"])
        page.focused = true                                             // You click the box, then try again
        engine.submit()
        _ = try await end()
        XCTAssertEqual(page.entries, ["Sold 28 items"])
    }
}

@MainActor final class DryRunAskTests: DryRun {
    /// Sending always asks first, for every item. Any text instead of Enter is a no
    func testAsksBeforeSending() async throws {
        page.saveName = "Send"
        try teach("Sold 25 items")
        enter("1 28 1 5")
        for n in 0..<2 {
            try await wait("question \(n)") { self.engine.phase == .asking }
            XCTAssertEqual(page.entries.count, n)
            if n == 1 { engine.numberInput = "no" }
            engine.submit()
            if n == 0 { try await wait("sent") { self.page.entries.count == 1 } }
        }
        _ = try await end()
        XCTAssertEqual(page.entries, ["Sold 28 items"])
    }
    func testLearnedPage() throws {
        try teach("Sold 25 items")
        var m = Move(); m.steps = [.init(.click, text: "簽到")]
        engine.startTeachingForTest(); engine.learned(m, [:])
        XCTAssertEqual(engine.draft?.number, "2"); XCTAssertEqual(engine.draft?.name, "簽到")
        engine.draft?.number = "1"; XCTAssertNotNil(engine.draftProblem)
        engine.saveDraft(); XCTAssertEqual(engine.phase, .learned, "a used number is not saved")
        engine.stop(); XCTAssertEqual(engine.phase, .idle); XCTAssertEqual(engine.store.moves.count, 1)
        engine.recoverTaught(); XCTAssertEqual(engine.phase, .learned)
        engine.draft?.number = "7"; engine.saveDraft()
        XCTAssertEqual(engine.store.moves.map(\.number), [1, 7]); XCTAssertEqual(engine.phase, .idle)
    }
}

extension Engine {
    /// Without watching the real mouse
    @MainActor func startTeachingForTest() { phase = .teaching }
}
