import XCTest
@testable import Kururuhand

/// What a typed line means. A mistake here types a wrong number into a real form.
final class LineTests: XCTestCase {
    static func type(_ text: String) -> Move.Step { var s = Move.Step(.type, text: text); s.parts = Words.split(text); return s }
    static func move(_ n: Int, _ name: String, _ text: String?) -> Move {
        var m = Move(name: name); m.number = n
        m.steps = [.init(.click, text: "New")] + (text.map { [type($0)] } ?? []) + [.init(.click, text: "Save")]
        return m
    }
    let all = [move(1, "售出", "售出 25 件"), move(2, "退貨", "退貨 3 件"), move(3, "入貨", "入貨 9 件"), move(4, "簽到", nil), move(5, "Van", "Box 12 from 9:30")]
    func read(_ s: String) -> Line { Line.read(s, all) }
    func typed(_ s: String) -> [String] { read(s).jobs.map { $0.filled.steps.filter { $0.kind == .type }.map(\.text).joined() } }

    func testSeveralItems() {
        let l = read("1 28 2 5 1 41 3 17")
        XCTAssertTrue(l.ready)
        XCTAssertEqual(l.jobs.map(\.move.number), [1, 2, 1, 3])
        XCTAssertEqual(typed("1 28 2 5 1 41 3 17"), ["售出 28 件", "退貨 5 件", "售出 41 件", "入貨 17 件"])
        XCTAssertEqual(typed("4 1 28 4"), ["", "售出 28 件", ""], "one without a value")
        XCTAssertEqual(typed("5 7 10:15"), ["Box 7 from 10:15"], "two values")
    }
    func testOtherWaysOfTyping() {
        for s in ["1 28 2 5", "  1  28   2 5 ", "1 28, 2 5", "1 28、2 5", "1 28，2 5", "１ ２８ ２ ５", "1\n28\t2 5"] { XCTAssertEqual(typed(s), ["售出 28 件", "退貨 5 件"], s) }
        XCTAssertEqual(typed("1 1,200"), ["售出 1,200 件"])
        XCTAssertEqual(typed("1 2.5"), ["售出 2.5 件"])
        XCTAssertEqual(typed("1 -3"), ["售出 -3 件"])
    }
    func testNeverStartsWhenUnsure() {
        for s in ["", " ", "9", "0", "1", "1 28 2", "1 28 9", "1 abc", "1 28,2 5", "1 28 x", "1 28 2 5 7", "5 7", "-1 28", "99999999999999999999"] { XCTAssertFalse(read(s).ready, s) }
        XCTAssertNotNil(read("1 28 2").missing); XCTAssertNil(read("1 28 2").error)
        XCTAssertNotNil(read("9").error)
        XCTAssertEqual(read("1 28 2").jobs.count, 2, "what is there so far is still listed")
    }
    func testUnfinishedMoveCannotRun() {
        var m = Self.move(1, "x", nil); m.steps.append(.init(.type))
        XCTAssertNotNil(Line.read("1", [m]).error)
    }
    func testHowAnItemReads() {
        func say(_ s: String) -> String { read(s).jobs.map { $0.words.map { $0.text ?? "?" }.joined() }.joined(separator: "|") }
        XCTAssertEqual(say("1 28 4 2"), "售出 28 件|簽到|退貨 ? 件")
        XCTAssertEqual(say("5 7 10:15"), "Van Box 7 from 10:15", "the name goes in front when the sentence does not say it")
        XCTAssertEqual(read("1 28").jobs[0].words.filter(\.varies).map(\.text), ["28"])
    }

    func testWords() {
        func marked(_ s: String) -> [String] { Words.split(s).filter(\.varies).map(\.text) }
        XCTAssertEqual(marked("售出25件"), ["25"]); XCTAssertEqual(marked("Sold 25 on 2027-01-05 at 9:30 for $1,200.50"), ["25", "2027-01-05", "9:30", "1,200.50"])
        XCTAssertEqual(marked("今日休息"), [])
        for s in ["售出25件", " a  b\n1 ", "", "😀 3 杯☕️", "3.5."] { XCTAssertEqual(Words.split(s).map(\.text).joined(), s, "nothing may get lost") }
    }
    /// Rewriting a word keeps the other marks
    func testRewriting() {
        var s = Self.type("Sold 25 to Amy")
        s.parts![4].varies = true; XCTAssertEqual(s.parts![4].text, "to")
        s.parts![4].varies = false; s.parts![6].varies = true                 // Amy changes too
        func marked() -> [String] { s.parts!.filter(\.varies).map(\.text) }
        s.retype("Sold 25 to Amy today"); XCTAssertEqual(marked(), ["25", "Amy"])
        s.retype("Sold 250 to Amy today"); XCTAssertEqual(marked(), ["250", "Amy"])
        s.parts![2].varies = false                                            // You said this number stays the same
        s.retype("Sold 250 to Amy today!"); XCTAssertEqual(marked(), ["Amy"])
        XCTAssertEqual(s.parts!.map(\.text).joined(), s.text)
    }

    func testLastButtonGetsTheHammer() {
        let m = Self.move(1, "x", "售出 25 件")
        XCTAssertEqual(m.steps.indices.filter(m.finishes), [2])
        XCTAssertEqual(all[3].steps.indices.filter(all[3].finishes), [1], "it says Save")
        var plain = Move(); plain.steps = [.init(.click, text: "簽到")]
        XCTAssertFalse(plain.finishes(0))
    }

    @MainActor func testNumbers() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = MoveStore(dir: dir)
        XCTAssertEqual(store.free, 1)
        for m in all.reversed() { try store.save(m) }
        XCTAssertEqual(store.moves.map(\.number), [1, 2, 3, 4, 5]); XCTAssertEqual(store.free, 6)
        XCTAssertNotNil(store.trouble(number: "2", for: UUID())); XCTAssertNil(store.trouble(number: "2", for: all[1].id)); XCTAssertNil(store.trouble(number: "6", for: UUID()))
        for s in ["", "0", "-1", "a", "10000", "1 2"] { XCTAssertNotNil(store.trouble(number: s, for: UUID()), s) }
        XCTAssertEqual(MoveStore(dir: dir).moves, store.moves, "numbers and marks are saved")
        // A file from before numbers existed still opens
        let old = dir.appendingPathComponent(all[0].id.uuidString + "/move.json")
        var j = try JSONSerialization.jsonObject(with: Data(contentsOf: old)) as! [String: Any]
        j["number"] = nil
        j["steps"] = (j["steps"] as! [[String: Any]]).map { s in var s = s; s["parts"] = nil; return s }
        try JSONSerialization.data(withJSONObject: j).write(to: old)
        let back = MoveStore(dir: dir)
        XCTAssertNil(back.trouble); XCTAssertEqual(back.moves.count, 5); XCTAssertNil(back.moves.last?.number)
        let desk = Desk()
        desk.renumber(back.moves.last!, to: "2", back); XCTAssertNil(back.moves.last?.number, "2 is taken")
        desk.renumber(back.moves.last!, to: "1", back); XCTAssertEqual(back.moves.first?.number, 1)
        desk.rename(back.moves[0], to: " 賣出 ", back); XCTAssertEqual(back.moves[0].name, "賣出"); XCTAssertEqual(back.moves[0].number, 1)
    }
}
