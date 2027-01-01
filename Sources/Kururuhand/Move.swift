import AppKit
import Foundation

/// A move is a list of steps, stored in moves/<id>/move.json with its pictures in the same folder.
struct Move: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var number: Int?                     // What you type to start it
    var steps: [Step] = []

    /// The words that change every time, as they were when taught, in the order they are typed
    var slots: [String] { steps.filter { $0.kind == .type }.flatMap { ($0.parts ?? []).filter(\.varies).map(\.text) } }
    /// Which steps end it: the last click after something was typed, or a button that says so. These get the hammer
    func finishes(_ i: Int) -> Bool {
        guard steps.indices.contains(i), steps[i].kind == .click else { return false }
        if ["save", "done", "submit", "儲存", "保存", "存檔", "完成", "提交"].contains(MoveFinder.normal(steps[i].text)) { return true }
        return steps[..<i].contains { $0.kind == .type || $0.kind == .ask } && !steps[(i + 1)...].contains { $0.kind != .wait }
    }
    /// A first guess for the name: what was typed, or the last button
    var guess: String {
        let typed = steps.filter { $0.kind == .type }.flatMap { $0.parts ?? [] }.first { !$0.varies && $0.text.contains(where: \.isLetter) }?.text
        let s = typed ?? steps.last { $0.kind == .click && !$0.text.isEmpty }?.text ?? ""
        return String(s.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).prefix(20))
    }

    struct Key: Codable, Equatable {
        var code: UInt16, command = false, shift = false, option = false, control = false
        /// Enter (and ⌘Enter) may send something. ⇧Enter is usually a new line
        var sends: Bool { (code == 36 || code == 76) && !shift }
        var name: String {
            let known: [UInt16: String] = [36: "Enter", 76: "Enter", 48: "Tab", 49: L("Space", "空格鍵"), 51: "Delete", 117: "Forward Delete", 123: "←", 124: "→", 125: "↓", 126: "↑",
                                           115: "Home", 119: "End", 116: "Page Up", 121: "Page Down", 0: "A", 8: "C", 9: "V", 7: "X", 6: "Z", 1: "S", 3: "F",
                                           35: "P", 45: "N", 17: "T", 13: "W", 15: "R", 37: "L", 31: "O"]
            return (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + (known[code] ?? L("Key \(code)", "按鍵 \(code)"))
        }
    }

    struct Step: Codable, Identifiable, Equatable {
        enum Kind: String, Codable, CaseIterable { case click, type, key, wait, ask, pause }
        /// What to do with the reply: type it, or click the button with those words
        enum Answer: String, Codable { case type, click }

        var id = UUID()
        var kind: Kind
        var text = ""                    // click / wait: text to find; type: text to type; ask / pause: what to ask
        var parts: [Words.Part]?         // type: the same text cut into words, with the ones that change marked
        var key: Key?
        var answer = Answer.type
        var app: String?                 // The app it happens in (bundle id)
        var double = false
        var confirm = false              // Ask me before clicking
        var scroll = false               // Scrolling was needed when this was taught
        var patience = 20.0              // Longest wait in seconds
        var note = ""                    // Something for you to fix

        // Only for click
        var offset = CGPoint.zero        // Distance between the click and the words
        var spot = CGPoint.zero          // Where on screen it was taught
        var around = CGRect.zero         // What the context picture covers, relative to the click
        var icon: String?, context: String?

        init(_ kind: Kind, text: String = "") { self.kind = kind; self.text = text }

        /// Changes what is typed and keeps the marks
        mutating func retype(_ s: String) { parts = Words.keep(parts ?? Words.split(text), in: s); text = s }

        var title: String {
            switch kind {
            case .click: return (double ? L("Double-click", "按兩下") : L("Click", "按")) + (text.isEmpty ? L(" that icon", "該圖示") : L(" “\(text)”", "「\(text)」"))
            case .type: return L("Type “\(text)”", "輸入「\(text)」")
            case .key: return L("Press \(key?.name ?? "?")", "按 \(key?.name ?? "?")")
            case .wait: return L("Wait for “\(text)”", "等待「\(text)」出現")
            case .ask: return L("Ask me: \(text)", "詢問我：\(text)")
            case .pause: return L("Wait for me: \(text)", "停下等我：\(text)")
            }
        }
        /// Not filled in, so it cannot run
        var lacks: Bool {
            switch kind {
            case .click: return text.isEmpty && icon == nil
            case .type, .wait: return text.isEmpty
            case .key: return key == nil
            case .ask, .pause: return false
            }
        }
        /// Paying, deleting and sending always ask first. This cannot be turned off
        var mustConfirm: Bool { kind == .click && Danger.matches(text) || kind == .key && key?.sends == true }
    }

    func problem() -> String? {
        if steps.isEmpty { return L("There are no steps", "沒有步驟") }
        for (i, s) in steps.enumerated() {
            let n = L("Step \(i + 1): ", "第 \(i + 1) 步：")
            switch s.kind {
            case .click where s.text.isEmpty && s.icon == nil: return n + L("nothing to click yet", "未說明點擊甚麼")
            case .type where s.text.isEmpty: return n + (s.note.isEmpty ? L("nothing to type yet", "未填寫要輸入的文字") : s.note)
            case .wait where s.text.isEmpty: return n + L("no text to wait for yet", "未說明等待甚麼文字")
            case .key where s.key == nil: return n + L("no key yet", "未說明按哪個鍵")
            default: break
            }
        }
        return nil
    }
}

/// Words about paying, deleting or sending
enum Danger {
    private static let words = try! NSRegularExpression(
        pattern: #"付款|付費|支付|購買|買|落單|結帳|結賬|課金|儲值|充值|增值|轉賬|轉帳|匯款|訂閱|續訂|刪除|删除|移除|清空|送出|提交|發送|傳送|寄出|發佈|發布"#
            + #"|\b(pay|buy|purchase|checkout|check out|place order|order now|subscribe|top ?up|transfer|delete|remove|erase|discard|send|submit|post|publish|confirm payment)\b"#
            + #"|(HK|US|NT)?[$¥€£]\s?\d"#, options: .caseInsensitive)
    static func matches(_ s: String) -> Bool { words.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
}

/// All moves, one folder each. Deleting moves the folder to the Trash.
@MainActor
final class MoveStore: ObservableObject {
    @Published private(set) var moves: [Move] = []
    @Published private(set) var trouble: String?
    let dir: URL

    init(dir: URL = Settings.dir.appendingPathComponent("moves", isDirectory: true)) {
        self.dir = dir
        let folders = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var bad = 0
        for f in folders where f.hasDirectoryPath {
            if let d = try? Data(contentsOf: f.appendingPathComponent("move.json")), let m = try? JSONDecoder().decode(Move.self, from: d) { moves.append(m) } else { bad += 1 }
        }
        sort()
        if bad > 0 { trouble = L("\(bad) could not be read (the files are still in the moves folder)", "有 \(bad) 項無法讀取（檔案仍在 moves 資料夾）") }
    }

    func folder(_ id: UUID) -> URL { dir.appendingPathComponent(id.uuidString, isDirectory: true) }
    func image(_ name: String?, of id: UUID) -> CGImage? { name.flatMap { ScreenReader.loadPNG(folder(id).appendingPathComponent($0)) } }

    func save(_ m: Move, images: [String: CGImage] = [:]) throws {
        try FileManager.default.createDirectory(at: folder(m.id), withIntermediateDirectories: true)
        for (name, img) in images { try ScreenReader.savePNG(img, to: folder(m.id).appendingPathComponent(name)) }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(m).write(to: folder(m.id).appendingPathComponent("move.json"), options: .atomic)
        if let i = moves.firstIndex(where: { $0.id == m.id }) { moves[i] = m } else { moves.append(m) }
        sort()
    }
    private func sort() { moves.sort { ($0.number ?? .max, $0.name) < ($1.number ?? .max, $1.name) } }
    /// The next unused number
    var free: Int { (moves.compactMap(\.number).max() ?? 0) + 1 }
    /// Why it cannot have this number, or nil
    func trouble(number s: String, for id: UUID) -> String? {
        guard let n = Int(s), (1...9999).contains(n) else { return L("Use a number from 1 to 9999", "請用 1 至 9999 的號碼") }
        return moves.first { $0.number == n && $0.id != id }.map { L("\(n) is already “\($0.name)”", "\(n) 號已用於「\($0.name)」") }
    }

    /// Moves it to the Trash and returns where it went
    func trash(_ id: UUID) throws -> URL? {
        var to: NSURL?
        try FileManager.default.trashItem(at: folder(id), resultingItemURL: &to)
        moves.removeAll { $0.id == id }
        return to as URL?
    }
    func restore(_ m: Move, from url: URL) throws {
        try FileManager.default.moveItem(at: url, to: folder(m.id))
        moves.append(m)
        sort()
    }
}
