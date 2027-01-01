import AppKit
import XCTest
@testable import Kururuhand

/// Tests “teach once → perform” on drawn screens. Never moves the real cursor.
final class MoveTests: XCTestCase {
    struct Item { var text: String, at: CGPoint, color = NSColor.systemBlue }

    /// 1200×800 pt, 2x. at = the middle of the button (origin top left). text "*" = a star icon without words
    func screen(_ items: [Item]) -> ScreenShot {
        let ctx = CGContext(data: nil, width: 2400, height: 1600, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: 2, y: 2)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 1200, height: 800).fill()
        for i in items {
            let c = CGPoint(x: i.at.x, y: 800 - i.at.y)
            if i.text == "*" {
                let p = NSBezierPath()
                for k in 0..<10 {
                    let a = Double(k) * .pi / 5 + .pi / 2, r = k % 2 == 0 ? 16.0 : 7
                    let q = NSPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                    if k == 0 { p.move(to: q) } else { p.line(to: q) }
                }
                i.color.setFill(); p.fill()
                continue
            }
            let plain = i.color == .clear
            let s = NSAttributedString(string: i.text, attributes: [.font: NSFont.systemFont(ofSize: 17, weight: .medium), .foregroundColor: plain ? NSColor.black : .white])
            let z = s.size()
            if !plain { i.color.setFill(); NSBezierPath(roundedRect: NSRect(x: c.x - z.width / 2 - 22, y: c.y - 18, width: z.width + 44, height: 36), xRadius: 8, yRadius: 8).fill() }
            s.draw(at: NSPoint(x: c.x - z.width / 2, y: c.y - z.height / 2))
        }
        return ScreenShot(image: ctx.makeImage()!, bounds: CGRect(x: 0, y: 0, width: 1200, height: 800))
    }
    func words(_ s: ScreenShot) throws -> [MoveFinder.Word] {
        try ScreenReader.ocr(s, languages: MoveFinder.languages).flatMap { MoveFinder.words(in: $0, shot: s) }
    }
    func teach(_ p: CGPoint, on s: ScreenShot) throws -> (step: Move.Step, icon: CGImage?, context: CGImage?) {
        MoveFinder.learn(click: p, words: try words(s), shot: s, clean: s)
    }
    func find(_ t: (step: Move.Step, icon: CGImage?, context: CGImage?), on s: ScreenShot) throws -> MoveFinder.Hit {
        MoveFinder.find(t.step, icon: t.icon, context: t.context, words: try words(s), shot: s)
    }
    func assertAt(_ h: MoveFinder.Hit, _ p: CGPoint, line: UInt = #line) {
        guard case .at(let q, _) = h else { return XCTFail("\(h)", line: line) }
        XCTAssertLessThan(hypot(q.x - p.x, q.y - p.y), 6, "\(q)", line: line)
    }

    func testFindsMovedButtonByText() throws {
        for name in ["簽到", "確定", "匯出報告", "Export", "Next page"] {
            let t = try teach(CGPoint(x: 312, y: 204), on: screen([.init(text: name, at: CGPoint(x: 300, y: 200))]))
            XCTAssertEqual(MoveFinder.normal(t.step.text), MoveFinder.normal(name))
            assertAt(try find(t, on: screen([.init(text: name, at: CGPoint(x: 800, y: 600)), .init(text: "其他", at: CGPoint(x: 200, y: 100))])), CGPoint(x: 812, y: 604))
        }
    }

    func testNeverPressesSimilarButton() throws {
        let t = try teach(CGPoint(x: 300, y: 200), on: screen([.init(text: "確定", at: CGPoint(x: 300, y: 200))]))
        guard case .none = try find(t, on: screen([.init(text: "不確定", at: CGPoint(x: 300, y: 200))])) else { return XCTFail() }
        let u = try teach(CGPoint(x: 300, y: 200), on: screen([.init(text: "Save", at: CGPoint(x: 300, y: 200))]))
        guard case .none = try find(u, on: screen([.init(text: "Save and close", at: CGPoint(x: 340, y: 200))])) else { return XCTFail() }
    }

    func testFindsIconWithoutText() throws {
        let t = try teach(CGPoint(x: 500, y: 300), on: screen([.init(text: "*", at: CGPoint(x: 500, y: 300), color: .systemOrange)]))
        XCTAssertEqual(t.step.text, "")
        assertAt(try find(t, on: screen([.init(text: "*", at: CGPoint(x: 900, y: 650), color: .systemOrange), .init(text: "Hello", at: CGPoint(x: 200, y: 100))])), CGPoint(x: 900, y: 650))
        guard case .none = try find(t, on: screen([.init(text: "Hello", at: CGPoint(x: 500, y: 300))])) else { return XCTFail() }
    }

    /// Every row has the same button: use the name beside it, and do not click when unsure
    func testSameButtonOnEveryRow() throws {
        func rows(_ names: [String]) -> ScreenShot {
            screen(names.enumerated().flatMap { i, n in [Item(text: n, at: CGPoint(x: 260, y: 200 + 70 * Double(i)), color: .clear), Item(text: "下載", at: CGPoint(x: 460, y: 200 + 70 * Double(i)))] })
        }
        let t = try teach(CGPoint(x: 460, y: 270), on: rows(["January", "Payroll", "Summary"]))
        assertAt(try find(t, on: rows(["New item", "January", "Payroll", "Summary"])), CGPoint(x: 460, y: 340))
        var far = t; far.context = nil; far.step.spot = CGPoint(x: 900, y: 700)
        guard case .many(3) = try find(far, on: rows(["January", "Payroll", "Summary"])) else { return XCTFail() }
    }

    func testDanger() {
        for s in ["付款", "確認購買", "刪除", "送出", "Pay now", "Delete", "Submit", "HK$ 38", "US$4.99", "Send"] { XCTAssertTrue(Danger.matches(s), s) }
        for s in ["簽到", "確定", "下一頁", "Export", "Display", "Next", "Sender name", "Payroll"] { XCTAssertFalse(Danger.matches(s), s) }
    }

    func testTypedText() {
        XCTAssertEqual(Teacher.typedStep(keys: "hello", composing: false, before: "", after: nil)?.text, "hello")
        XCTAssertEqual(Teacher.typedStep(keys: "hqi", composing: true, before: "我想", after: "我想和聲")?.text, "和聲")
        XCTAssertEqual(Teacher.typedStep(keys: "hqi", composing: true, before: "A 尾", after: "A 中文 尾")?.text, "中文 ")
        let blank = Teacher.typedStep(keys: "hqi", composing: true, before: "", after: nil)
        XCTAssertEqual(blank?.text, "")
        XCTAssertNotEqual(blank?.note, "")
        XCTAssertNil(Teacher.typedStep(keys: "", composing: false, before: "", after: nil))
    }

    @MainActor func testStoreRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let t = try teach(CGPoint(x: 300, y: 200), on: screen([.init(text: "簽到", at: CGPoint(x: 300, y: 200))]))
        var m = Move(name: "每日"); m.steps = [t.step]; m.steps[0].icon = "a.png"
        try MoveStore(dir: dir).save(m, images: ["a.png": t.icon!])
        let back = MoveStore(dir: dir)
        XCTAssertEqual(back.moves, [m])
        XCTAssertNotNil(back.image("a.png", of: m.id))
    }

    // MARK: A whole move

    /// A pretend app: a click on the right button opens the next page after a short wait
    @MainActor final class FakeApp {
        var pages: [ScreenShot], targets: [CGPoint?], page = 0, delay = 0
        var clicks: [CGPoint] = [], typed: [String] = [], asked: [MoveRunner.Prompt] = [], replies: [String] = []
        let blank: ScreenShot
        init(_ pages: [(ScreenShot, CGPoint?)], blank: ScreenShot) { self.pages = pages.map(\.0); targets = pages.map(\.1); self.blank = blank }
        func stage(images: [String: CGImage]) -> MoveRunner.Stage {
            .init(capture: { [self] in if delay > 0 { delay -= 1; return blank }; return pages[page] },
                  click: { [self] p, _ in
                      clicks.append(p)
                      if let t = targets[page], hypot(t.x - p.x, t.y - p.y) < 20, page + 1 < pages.count { page += 1; delay = 2 }
                  },
                  type: { [self] in typed.append($0) }, key: { _ in }, focus: { _ in },
                  ask: { [self] in
                      asked.append($0)
                      if case .stuck = $0, replies.isEmpty { throw CancellationError() }          // = Stop was pressed
                      return replies.isEmpty ? "" : replies.removeFirst()
                  },
                  scroll: { _ in }, say: { _, _ in }, image: { $0.flatMap { images[$0] } }, poll: 0.01)
        }
    }

    @MainActor func testTeachThenPerform() async throws {
        // Teach: 簽到 → 確定
        let a = try teach(CGPoint(x: 300, y: 200), on: screen([.init(text: "簽到", at: CGPoint(x: 300, y: 200))]))
        let b = try teach(CGPoint(x: 600, y: 400), on: screen([.init(text: "確定", at: CGPoint(x: 600, y: 400)), .init(text: "取消", at: CGPoint(x: 460, y: 400))]))
        var m = Move(name: "簽到"); m.steps = [a.step, b.step, .init(.wait, text: "成功"), .init(.ask, text: "寫乜?")]
        // Perform: the window moved and the second page takes a while
        let p1 = CGPoint(x: 700, y: 320), p2 = CGPoint(x: 900, y: 520)
        let app = FakeApp([(screen([.init(text: "簽到", at: p1)]), p1),
                           (screen([.init(text: "取消", at: CGPoint(x: 760, y: 520)), .init(text: "確定", at: p2)]), p2),
                           (screen([.init(text: "簽到成功", at: CGPoint(x: 600, y: 300), color: .clear)]), nil)], blank: screen([]))
        app.replies = ["多謝"]
        try await MoveRunner(stage: app.stage(images: [:])).run(m)
        XCTAssertEqual(app.page, 2)
        XCTAssertEqual(app.clicks.count, 2)
        XCTAssertEqual(app.typed, ["多謝"])
    }

    @MainActor func testAsksBeforePayingEvenIfNotTaught() async throws {
        // Taught as “next”, but now there is a price beside it
        let t = try teach(CGPoint(x: 300, y: 200), on: screen([.init(text: "下一步", at: CGPoint(x: 300, y: 200))]))
        var m = Move(); m.steps = [t.step]
        let p = CGPoint(x: 300, y: 200)
        let app = FakeApp([(screen([.init(text: "下一步", at: p), .init(text: "HK$ 38", at: CGPoint(x: 300, y: 228), color: .clear)]), p)], blank: screen([]))
        try await MoveRunner(stage: app.stage(images: [:])).run(m)
        XCTAssertEqual(app.asked.count, 1)
    }

    @MainActor func testStopsWithoutClickingWhenMissing() async throws {
        let t = try teach(CGPoint(x: 300, y: 200), on: screen([.init(text: "簽到", at: CGPoint(x: 300, y: 200))]))
        var m = Move(); m.steps = [t.step]; m.steps[0].patience = 0.5
        let app = FakeApp([(screen([.init(text: "維修中", at: CGPoint(x: 300, y: 200))]), nil)], blank: screen([]))
        do { try await MoveRunner(stage: app.stage(images: [:])).run(m); XCTFail() } catch is CancellationError {}
        XCTAssertTrue(app.clicks.isEmpty)
        guard case .stuck = app.asked.first else { return XCTFail() }
    }

    /// Stuck: trying again fails, you click it yourself, and it goes on with the next step
    @MainActor func testStuckThenSkipContinues() async throws {
        let t = try teach(CGPoint(x: 300, y: 200), on: screen([.init(text: "簽到", at: CGPoint(x: 300, y: 200))]))
        var m = Move(); m.steps = [t.step, .init(.type, text: "下一步")]; m.steps[0].patience = 0.3
        let app = FakeApp([(screen([.init(text: "維修中", at: CGPoint(x: 300, y: 200))]), nil)], blank: screen([]))
        app.replies = ["", MoveRunner.skip]
        try await MoveRunner(stage: app.stage(images: [:])).run(m)
        XCTAssertEqual(app.asked.count, 2)
        XCTAssertTrue(app.clicks.isEmpty)
        XCTAssertEqual(app.typed, ["下一步"])
    }
}
