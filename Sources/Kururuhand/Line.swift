import Foundation

/// One thing to do: a taught move with today's values
struct Job: Equatable, Identifiable {
    let id: Int                      // Its place in the line, from 0
    let move: Move, values: [String]

    /// The move with the values written into what it types
    var filled: Move {
        var m = move, left = values[...]
        for i in m.steps.indices where m.steps[i].kind == .type {
            guard var parts = m.steps[i].parts else { continue }
            for k in parts.indices where parts[k].varies { if let v = left.popFirst() { parts[k].text = v } }
            m.steps[i].text = parts.map(\.text).joined()
        }
        return m
    }
    /// How it reads on the HUD: “Sold 28”. varies = one of today's values (nil text = still missing)
    var words: [(text: String?, varies: Bool)] {
        var out: [(String?, Bool)] = [], left = values[...]
        for s in move.steps where s.kind == .type {
            guard let parts = s.parts, parts.contains(where: \.varies) else { continue }
            if !out.isEmpty { out.append((" · ", false)) }
            for p in parts { out.append(p.varies ? (left.popFirst(), true) : (p.text, false)) }
        }
        if out.isEmpty { return [(move.name, false)] }
        // The sentence may not say what it is about, so put the name in front
        if !out.contains(where: { $0.0?.localizedCaseInsensitiveContains(move.name) == true }) { out.insert((move.name + " ", false), at: 0) }
        return out
    }
    static func == (a: Job, b: Job) -> Bool { a.id == b.id && a.move == b.move && a.values == b.values }
}

/// What was typed: “1 28 2 5” = number 1 with 28, then number 2 with 5.
/// Every move knows how many values it needs, so spaces are enough.
struct Line: Equatable {
    var jobs: [Job] = []
    var error: String?               // Something is wrong
    var missing: String?             // Not finished typing
    var ready: Bool { !jobs.isEmpty && error == nil && missing == nil }

    static func read(_ text: String, _ moves: [Move]) -> Line {
        // A plain comma right after a digit may belong to a number (1,200), so it only separates with a space after it
        var words = text.split { $0.isWhitespace || "、，､".contains($0) }.map { ($0.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? String($0)) }
            .map { $0.hasSuffix(",") ? String($0.dropLast()) : $0 }[...]
        var line = Line()
        while let word = words.popFirst() {
            guard !word.isEmpty else { continue }
            guard let n = Int(word), let m = moves.first(where: { $0.number == n }) else {
                line.error = L("There is no number \(word)", "沒有 \(word) 號")
                return line
            }
            let slots = m.slots, values = Array(words.prefix(slots.count)), nth = line.jobs.count + 1
            words = words.dropFirst(slots.count)
            line.jobs.append(Job(id: nth - 1, move: m, values: values))
            if m.problem() != nil { line.error = L("Number \(n) is not finished. Edit it in the menu", "\(n) 號未完成，請在選單編輯"); return line }
            for (v, s) in zip(values, slots) where Words.isNumber(s) && !Words.isNumber(v) {
                line.error = L("Item \(nth) needs a number, not “\(v)”", "第 \(nth) 項要填數字")
                return line
            }
            if values.count < slots.count {
                line.missing = slots[values.count...].contains(where: Words.isNumber) ? L("Item \(nth) needs a number", "第 \(nth) 項欠數字") : L("Item \(nth) needs more", "第 \(nth) 項未填妥")
                return line
            }
        }
        return line
    }
}

/// Cuts what was typed while teaching into words you can tap
enum Words {
    struct Part: Codable, Equatable {
        var text: String
        var varies = false           // Different every time
        var blank: Bool { text.allSatisfy(\.isWhitespace) }
    }
    private static let number = #"\d+(?:[.,:/-]\d+)*"#
    private static let cut = try! NSRegularExpression(pattern: number + #"|\s+|[^\s\d]+"#)
    private static let whole = try! NSRegularExpression(pattern: #"^[-+]?(?:\d{1,3}(?:,\d{3})+|\d+)(?:[.:/-]\d+)*$"#)

    static func isNumber(_ s: String) -> Bool { whole.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }

    /// Numbers are marked as the part that changes
    static func split(_ s: String) -> [Part] {
        cut.matches(in: s, range: NSRange(s.startIndex..., in: s)).map {
            let t = String(s[Range($0.range, in: s)!])
            return Part(text: t, varies: isNumber(t))
        }
    }
    /// After rewriting the text: the words that stayed keep their marks
    static func keep(_ old: [Part], in s: String) -> [Part] {
        var new = split(s)
        for i in new.indices { new[i].varies = false }
        let head = zip(old, new).prefix { $0.text == $1.text }.count
        let tail = zip(old.reversed(), new.reversed()).prefix { $0.text == $1.text }.count
        for i in 0..<head { new[i].varies = old[i].varies }
        for i in 0..<min(tail, new.count - head) { new[new.count - 1 - i].varies = old[old.count - 1 - i].varies }
        // A changing word that was itself rewritten (25 → 30) still changes
        let a = old.dropFirst(head).dropLast(max(0, min(tail, old.count - head))), b = new.indices.dropFirst(head).dropLast(max(0, min(tail, new.count - head)))
        if a.contains(where: \.varies) { for i in b where b.count == 1 || isNumber(new[i].text) { new[i].varies = !new[i].blank } }
        return new
    }
}
