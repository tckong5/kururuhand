import AppKit
import ApplicationServices

/// Just learned: it still needs a number and a name
struct Draft: Equatable {
    var move: Move, images: [String: CGImage]
    var number: String, name: String
}

/// Teaching, performing and asking you
extension Engine {

    // MARK: Teaching

    func toggleTeaching() { if phase == .teaching { endTeaching() } else { startTeaching() } }

    func startTeaching() {
        guard phase == .idle, desk.move == nil else { return }
        guard Self.permitted else { checkPermissions(); return }
        pressYellow()
        desk.endEdit()
        taught = []
        discarded = nil
        headline = nil
        numberInput = ""
        status = ""
        phase = .teaching
        let t = Teacher()
        t.onChange = { [weak self] steps, warning in
            guard let self, phase == .teaching else { return }
            taught = steps
            status = warning ?? ""
        }
        teacher = t
        t.start()
    }

    /// keep = false: throw this one away
    func endTeaching(keep: Bool = true) {
        guard phase == .teaching, let t = teacher else { return }
        teacher = nil
        if keep { pressYellow() }
        status = L("Sorting out the steps…", "正在整理步驟…")
        Task {
            let (m, images) = await t.finish()
            learned(m, images, keep: keep)
        }
    }

    /// After a stray Esc it can come back, until the next teaching or Quit
    func learned(_ m: Move, _ images: [String: CGImage], keep: Bool = true) {
        taught = []
        status = ""
        guard !m.steps.isEmpty else {
            phase = .idle
            headline = keep ? .init(title: L("Nothing was learned", "未有學到"), sub: L("No clicks or typing seen", "未見到點擊或輸入"), bad: true) : nil
            return
        }
        let d = Draft(move: m, images: images, number: String(store.free), name: m.guess)
        if keep { draft = d; phase = .learned; focusInput() } else { discarded = d; phase = .idle }
    }

    func recoverTaught() {
        guard phase == .idle, let d = discarded else { return }
        discarded = nil
        headline = nil
        draft = d
        phase = .learned
    }
    func discardDraft() {
        guard phase == .learned else { return }
        discarded = draft
        draft = nil
        phase = .idle
    }

    /// Why it cannot be saved yet, or nil
    var draftProblem: String? {
        guard let d = draft else { return nil }
        return store.trouble(number: d.number.trimmingCharacters(in: .whitespaces), for: d.move.id) ?? d.move.problem()
    }
    func saveDraft() {
        guard phase == .learned, let d = draft, draftProblem == nil else { return }
        let name = String(d.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))
        guard !name.isEmpty else { return }
        var m = d.move
        m.number = Int(d.number.trimmingCharacters(in: .whitespaces))
        m.name = name
        do { try store.save(m, images: d.images) } catch {
            status = L("Could not save: \(error.localizedDescription)", "無法儲存：\(error.localizedDescription)")
            return
        }
        pressYellow()
        draft = nil
        status = ""
        phase = .idle
        headline = .init(title: L("Saved", "已儲存"), sub: L("Ready for the next line", "可以輸入下一行"))
        focusInput()
    }

    // MARK: Performing

    /// Tries one that is being edited, with the values from when it was taught
    func attempt(_ m: Move) { perform([Job(id: 0, move: m, values: m.slots)]) }

    func perform(_ list: [Job]) {
        guard phase == .idle, !list.isEmpty else { return }
        guard Self.permitted else { checkPermissions(); return }
        if let m = list.first(where: { $0.move.problem() != nil })?.move { headline = .init(title: L("Not finished", "未完成"), sub: m.problem() ?? "", bad: true); return }
        pressYellow()
        jobs = list
        jobIndex = 0
        begin { [self] in
            for (i, j) in list.enumerated() {
                jobIndex = i
                // The page may still be saving the last one
                if i > 0 { try await Task.sleep(nanoseconds: 300_000_000); try await settle() }
                let m = j.filled
                try await MoveRunner(stage: stage(m)).run(m)
            }
            return .init(title: L("Done", "完成"), sub: L("Ready for the next line", "可以輸入下一行"))
        }
    }

    private func stage(_ m: Move) -> MoveRunner.Stage {
        var at = 0
        /// What the hand holds while this step looks for its place
        func hold() { tool = m.steps[at].kind == .click || m.steps[at].kind == .wait ? .radar : m.steps[at].kind == .type ? .stamp : .fingers }
        return .init(
            capture: { try await ScreenReader.capture() },
            click: { [self] p, double in
                let last = m.finishes(at)
                if last { aim = ScreenReader.buttonFrame(at: p, in: try await ScreenReader.capture())?.insetBy(dx: -8, dy: -8) ?? CGRect(x: p.x - 60, y: p.y - 22, width: 120, height: 44) }
                try await reach(p, with: last ? .hammer : .fingers)
                try await click(p, double: double)
            },
            type: { [self] in try await stamp($0) },
            key: { [self] in mouse.press($0); try await Task.sleep(nanoseconds: 200_000_000) },
            focus: { [self] in try await focus($0) },
            ask: { [self] in
                let a = try await ask($0)
                hold()
                return a
            },
            scroll: { [self] down in
                let b = CGDisplayBounds(CGMainDisplayID())
                try await pull(to: lastClick ?? CGPoint(x: b.midX, y: b.midY))
                mouse.scroll(lines: down ? Settings.scrollLines : -Settings.scrollLines)
                try await Task.sleep(nanoseconds: 350_000_000)
            },
            say: { [self] i, s in at = i; status = s; hold() },
            image: { [store] in store.image($0, of: m.id) }
        )
    }

    /// Puts the text in all at once, as the stamp comes down. If nothing at all changes on screen there was nowhere to type
    private func stamp(_ text: String) async throws {
        try await settle()                               // The page with the box may still be opening
        let box = Self.focusedBox()
        try await reach(box.map { CGPoint(x: $0.midX, y: $0.midY) } ?? lastClick ?? mouse.location, with: .stamp)
        let before = try await ScreenReader.capture()
        try Task.checkCancellation()
        onPress?()
        if toolReady != nil { try await Task.sleep(nanoseconds: 260_000_000) }
        try Task.checkCancellation()
        await mouse.paste(text)
        tool = .fingers
        for _ in 0..<4 {
            try Task.checkCancellation()
            if ScreenReader.changed(before.bounds, before, try await ScreenReader.capture(), over: 0) != false { return }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        throw MoveError.say(L("The text did not appear. Click the box, then try again", "文字未有出現。請先點擊輸入欄，再按重試"))
    }

    /// Where the keyboard is, in cursor coordinates. nil = the app does not say, or it is the whole page
    private static func focusedBox() -> CGRect? {
        #if DEBUG
        if ScreenReader.fake != nil { return nil }
        #endif
        var f: CFTypeRef?, at: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &f) == .success, let f, CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        let e = f as! AXUIElement
        guard AXUIElementCopyAttributeValue(e, kAXPositionAttribute as CFString, &at) == .success, AXUIElementCopyAttributeValue(e, kAXSizeAttribute as CFString, &size) == .success,
              let at, let size, CFGetTypeID(at) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(at as! AXValue, .cgPoint, &p)
        AXValueGetValue(size as! AXValue, .cgSize, &s)
        let r = CGRect(origin: p, size: s), b = CGDisplayBounds(CGMainDisplayID())
        guard s.width > 8, s.height > 8, s.width * s.height < b.width * b.height * 0.4, b.contains(CGPoint(x: r.midX, y: r.midY)) else { return nil }
        return r
    }

    /// Switches to the app a step needs, opening it if necessary. nil = back to the previous one
    private func focus(_ app: String?) async throws {
        #if DEBUG
        if ScreenReader.fake != nil { return }
        #endif
        guard let app else { try await focusPage(); return }
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier != app else { return }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else { return }
        NSApp.activate()                                 // Only the front app may bring another app forward
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
        try await Task.sleep(nanoseconds: 500_000_000)
    }

    // MARK: Asking you

    private func ask(_ p: MoveRunner.Prompt) async throws -> String {
        reply = nil
        numberInput = ""
        prompt = p
        tool = .fingers
        switch p {
        case .answer(let q): status = q.isEmpty ? L("Type the answer, then press Enter", "輸入答案，然後按 Enter") : q
        case .confirm(let what): status = L("Next: “\(what)”. Go ahead?", "下一步會按「\(what)」，是否繼續？")
        case .stuck(let why): status = why
        case .pause(let what): status = what.isEmpty ? L("Your turn. Press Enter when done", "請先自行操作，完成後按 Enter") : what
        }
        phase = .asking
        focusInput()
        while reply == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        prompt = nil
        phase = .acting
        return reply ?? ""
    }

    func answerPrompt(_ text: String) {
        guard phase == .asking, let prompt, reply == nil else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch prompt {
        case .answer where t.isEmpty: return
        case .stuck where !t.isEmpty && t != MoveRunner.skip: return
        case .confirm where !t.isEmpty: stop(); return   // Any text is not a yes
        default: break
        }
        if t != MoveRunner.skip { pressYellow() }
        numberInput = ""
        reply = t
    }
}
