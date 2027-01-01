import CoreGraphics
import Foundation

enum MoveError: LocalizedError {
    case notFound(String), many(String, Int), unknownAnswer(String), say(String)
    var errorDescription: String? {
        switch self {
        case .notFound(let s): return L("Cannot find it: \(s)", "找不到：\(s)")
        case .many(let s, let n): return L("There are \(n) of these and I cannot tell which: \(s)", "有 \(n) 個相同的項目，無法分辨應按哪一個：\(s)")
        case .unknownAnswer(let s): return L("There is no “\(s)” button on screen", "畫面上沒有「\(s)」按鈕")
        case .say(let s): return s
        }
    }
}

/// Performs a move step by step. Clicking and screenshots come from Stage, so tests can use a fake screen.
@MainActor
struct MoveRunner {
    enum Prompt: Equatable { case answer(String), confirm(String), pause(String), stuck(String)
    }
    /// The reply when stuck: empty = try again, skip = you did it yourself, go to the next step
    static let skip = "skip"
    struct Stage {
        var capture: () async throws -> ScreenShot
        var click: (CGPoint, _ double: Bool) async throws -> Void
        var type: (String) async throws -> Void
        var key: (Move.Key) async throws -> Void
        var focus: (String?) async throws -> Void
        var ask: (Prompt) async throws -> String
        var scroll: (_ down: Bool) async throws -> Void
        var say: (Int, String) -> Void
        var image: (String?) -> CGImage?
        var poll = 0.35
    }
    let stage: Stage

    func run(_ move: Move) async throws {
        var app = move.steps.first?.app
        try await stage.focus(app)
        for (i, step) in move.steps.enumerated() {
            try Task.checkCancellation()
            stage.say(i, step.title)
            if let a = step.app, a != app { app = a; try await stage.focus(a) }
            while true {
                do { try await perform(step, app: app); break } catch let e as MoveError {
                    // No need to start over: wait here for your choice
                    let a = try await stage.ask(.stuck(e.localizedDescription))
                    try await stage.focus(app)
                    if a == Self.skip { break }
                    stage.say(i, step.title)
                }
            }
        }
    }

    private func perform(_ step: Move.Step, app: String?) async throws {
        switch step.kind {
        case .click: try await click(step)
        case .type: try await stage.type(step.text)
        case .key:
            guard let k = step.key else { return }
            if k.sends {                                     // Enter may send a message or submit a form
                _ = try await stage.ask(.confirm(k.name))
                try await stage.focus(app)
            }
            try await stage.key(k)
        case .wait: try await wait(step)
        case .pause:
            _ = try await stage.ask(.pause(step.text))
            try await stage.focus(app)
        case .ask:
            let a = try await stage.ask(.answer(step.text))
            try await stage.focus(app)
            if step.answer == .type { try await stage.type(a) } else {
                var s = Move.Step(.click, text: a)
                s.patience = 4; s.scroll = step.scroll
                do { try await click(s) } catch MoveError.notFound { throw MoveError.unknownAnswer(a) }
            }
        }
    }

    func look() async throws -> (ScreenShot, [MoveFinder.Word]) {
        let shot = try await stage.capture()
        let words = try await Task.detached {
            try ScreenReader.ocr(shot, languages: MoveFinder.languages).flatMap { MoveFinder.words(in: $0, shot: shot) }
        }.value
        return (shot, words)
    }

    /// asked = you were asked just now
    func click(_ step: Move.Step, asked: Bool = false) async throws {
        var (p, near) = try await locate(step)
        if !asked, step.confirm || Danger.matches(step.text) || Danger.matches(near) {
            _ = try await stage.ask(.confirm(step.text.isEmpty ? (near.isEmpty ? L("that icon", "該圖示") : near) : step.text))
            try await stage.focus(nil)
            (p, near) = try await locate(step)               // The screen may have changed while you answered, so look again
        }
        try await stage.click(p, step.double)
    }

    /// Waits until the button shows up in the same place twice in a row (not still sliding in)
    func locate(_ step: Move.Step) async throws -> (CGPoint, String) {
        let icon = stage.image(step.icon), context = stage.image(step.context)
        let end = Date().addingTimeInterval(step.patience)
        var last: CGPoint?, many = 0, tries = 0
        repeat {
            try Task.checkCancellation()
            let (shot, words) = try await look()
            let hit = await Task.detached { MoveFinder.find(step, icon: icon, context: context, words: words, shot: shot) }.value
            switch hit {
            case .at(let p, let near):
                if let l = last, hypot(l.x - p.x, l.y - p.y) < 3 { return (p, near) }
                last = p
            case .many(let n): many = n; last = nil
            case .none:
                many = 0; last = nil; tries += 1
                if step.scroll, tries > 3 { try await stage.scroll(tries % 24 < 16) }      // It needed scrolling when it was taught
            }
            try await Task.sleep(nanoseconds: UInt64(stage.poll * 1e9))
        } while Date() < end
        throw many > 1 ? MoveError.many(step.title, many) : MoveError.notFound(step.title)
    }

    private func wait(_ step: Move.Step) async throws {
        let end = Date().addingTimeInterval(step.patience)
        repeat {
            try Task.checkCancellation()
            if MoveFinder.shows(step.text, words: try await look().1) { return }
            try await Task.sleep(nanoseconds: UInt64(stage.poll * 1e9))
        } while Date() < end
        throw MoveError.notFound(step.title)
    }
}
