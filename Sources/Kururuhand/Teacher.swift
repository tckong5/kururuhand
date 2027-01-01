import AppKit
import ApplicationServices
import Carbon.HIToolbox
import QuartzCore

/// Watches you do something once and records the steps.
/// The screen changes right after a click, so it keeps taking pictures and uses the one from before.
/// Pictures stay in memory; only a small area around each button is saved. The system protects password fields, so those keys are never seen or stored.
@MainActor
final class Teacher {
    private struct Frame { let shot: ScreenShot; let done: Double; let cursor: CGPoint }

    private(set) var move = Move()
    private(set) var images: [String: CGImage] = [:]
    var onChange: (([Move.Step], _ warning: String?) -> Void)?

    private var frames: [Frame] = []
    private var monitors: [Any] = []
    private var loop: Task<Void, Never>?
    private var pending: [Task<Void, Never>] = []
    private var down: (at: CGPoint, id: UUID)?
    private var scrolled = false
    private var secure = false
    // Text being typed
    private var typed = ""
    private var composing = false                       // An input method is active: the keys are not the text
    private var field: AXUIElement?
    private var fieldBefore = "", fieldNow: String?
    private var typingApp: String?

    func start() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .scrollWheel, .keyDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.saw(e) }
        }) { monitors.append(m) }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                let cursor = CGEvent(source: nil)?.location ?? .zero
                if let shot = try? await ScreenReader.capture() { self?.keep(Frame(shot: shot, done: CACurrentMediaTime(), cursor: cursor)) }
                self?.watchField()
                try? await Task.sleep(nanoseconds: 180_000_000)
            }
        }
    }

    /// Stops, and hands over once the text has been recognised
    func finish() async -> (Move, [String: CGImage]) {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        loop?.cancel()
        endTyping()
        for t in pending { await t.value }
        frames = []
        return (move, images)
    }

    private func keep(_ f: Frame) {
        frames.append(f)
        if frames.count > 6 { frames.removeFirst() }
    }

    private func add(_ s: Move.Step, _ warning: String? = nil) {
        move.steps.append(s)
        onChange?(move.steps, warning)
    }

    private func saw(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown: endTyping(); pressed(e)
        case .leftMouseUp:
            if let d = down, let p = e.cgEvent?.location, hypot(p.x - d.at.x, p.y - d.at.y) > 12 {
                move.steps.removeAll { $0.id == d.id }
                onChange?(move.steps, L("Dragging is not supported, so that was not recorded", "暫不支援拖曳，該動作未有記錄"))
            }
            down = nil
        case .rightMouseDown: onChange?(move.steps, L("Right-click is not supported, so that was not recorded", "暫不支援按右鍵，該動作未有記錄"))
        case .scrollWheel: scrolled = true
        case .keyDown: key(e)
        default: break
        }
    }

    // MARK: Clicking

    private func pressed(_ e: NSEvent) {
        guard let p = e.cgEvent?.location else { return }
        if e.clickCount == 2, let i = move.steps.indices.last, move.steps[i].kind == .click, hypot(move.steps[i].spot.x - p.x, move.steps[i].spot.y - p.y) < 6 {
            move.steps[i].double = true
            onChange?(move.steps, nil)
            return
        }
        guard let now = frames.last(where: { $0.done < e.timestamp }) ?? frames.first, now.shot.bounds.contains(p) else {
            onChange?(move.steps, frames.isEmpty ? L("Too fast. Wait a second before clicking", "速度太快，請稍等一秒再點擊") : L("Only the main display works, so that was not recorded", "只支援主螢幕，該動作未有記錄"))
            return
        }
        let clean = frames.last { $0.done < e.timestamp && hypot($0.cursor.x - p.x, $0.cursor.y - p.y) > 60 } ?? now
        var s = Move.Step(.click)
        s.spot = p
        s.app = Self.app(at: p)
        s.scroll = scrolled
        scrolled = false
        down = (p, s.id)
        add(s)
        let id = s.id, shot = now.shot, before = clean.shot
        pending.append(Task { [weak self] in
            let got = await Task.detached { () -> (Move.Step, CGImage?, CGImage?) in
                let words = ((try? ScreenReader.ocr(shot, languages: MoveFinder.languages)) ?? []).flatMap { MoveFinder.words(in: $0, shot: shot) }
                return MoveFinder.learn(click: p, words: words, shot: shot, clean: before)
            }.value
            self?.fill(id, got.0, icon: got.1, context: got.2)
        })
    }

    private func fill(_ id: UUID, _ got: Move.Step, icon: CGImage?, context: CGImage?) {
        guard let i = move.steps.firstIndex(where: { $0.id == id }) else { return }
        move.steps[i].text = got.text
        move.steps[i].offset = got.offset
        move.steps[i].around = got.around
        move.steps[i].confirm = got.confirm
        if let icon { let n = "\(id.uuidString)-icon.png"; images[n] = icon; move.steps[i].icon = n }
        if let context { let n = "\(id.uuidString)-context.png"; images[n] = context; move.steps[i].context = n }
        onChange?(move.steps, nil)
    }

    /// The app whose window was clicked
    private static func app(at p: CGPoint) -> String? {
        let mine = ProcessInfo.processInfo.processIdentifier
        for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != mine,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), r.contains(p),
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { continue }
            guard w[kCGWindowLayer as String] as? Int == 0, let a = NSRunningApplication(processIdentifier: pid), a.activationPolicy == .regular else { return nil }
            return a.bundleIdentifier
        }
        return nil
    }

    // MARK: Typing

    private func key(_ e: NSEvent) {
        let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
        guard e.keyCode != UInt16(kVK_Escape), !mods.isSuperset(of: [.control, .option]) else { return }      // Our own shortcuts
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let special: Set<UInt16> = [36, 76, 48, 115, 116, 117, 119, 121, 123, 124, 125, 126]
        let ime = Self.usingIME()
        if mods.contains(.command) || mods.contains(.control) || (special.contains(e.keyCode) && !(ime && composingNow)) {
            if mods.contains(.command), e.keyCode == 48 { return }               // ⌘Tab: later steps switch apps by themselves
            endTyping()
            var s = Move.Step(.key)
            s.key = Move.Key(code: e.keyCode, command: mods.contains(.command), shift: mods.contains(.shift),
                             option: mods.contains(.option), control: mods.contains(.control))
            s.app = app
            add(s)
            return
        }
        if typed.isEmpty, field == nil { beginTyping(app) }
        composing = composing || ime
        if e.keyCode == UInt16(kVK_Delete) { if !typed.isEmpty { typed.removeLast() } } else { typed += e.characters ?? "" }
    }

    /// While an input method is composing, Enter and the arrows belong to it, not to the app
    private var composingNow: Bool {
        guard composing, let field else { return false }
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, "AXTextInputMarkedRange" as CFString, &v) == .success, let v,
              CFGetTypeID(v) == AXValueGetTypeID() else { return false }
        var r = CFRange()
        return AXValueGetValue(v as! AXValue, .cfRange, &r) && r.length > 0
    }

    private static func usingIME() -> Bool {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let t = TISGetInputSourceProperty(src, kTISPropertyInputSourceType) else { return false }
        return Unmanaged<CFString>.fromOpaque(t).takeUnretainedValue() as String != kTISTypeKeyboardLayout as String
    }

    private func beginTyping(_ app: String?) {
        typingApp = app
        var f: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &f) == .success, let f else { return }
        let e = f as! AXUIElement
        field = e
        fieldBefore = Self.value(e) ?? ""
    }
    private static func value(_ e: AXUIElement) -> String? {
        var sub: CFTypeRef?, v: CFTypeRef?
        AXUIElementCopyAttributeValue(e, kAXSubroleAttribute as CFString, &sub)
        if sub as? String == kAXSecureTextFieldSubrole { return nil }
        AXUIElementCopyAttributeValue(e, kAXValueAttribute as CFString, &v)
        return v as? String
    }
    private func watchField() {
        if let field, let v = Self.value(field), !v.isEmpty { fieldNow = v }
        // A password field: the system hides the keys, so add a step for typing it yourself
        let s = IsSecureEventInputEnabled()
        if s, !secure, move.steps.last?.kind != .pause {
            endTyping()
            add(Move.Step(.pause, text: L("Type the password yourself, then press Enter", "請自行輸入密碼，完成後按 Enter")), L("Passwords are never seen or saved. I will stop and wait for you", "密碼不會被讀取或記錄，屆時會停下等候你自行輸入"))
        }
        secure = s
    }
    private func endTyping() {
        defer { typed = ""; composing = false; field = nil; fieldBefore = ""; fieldNow = nil }
        guard !typed.isEmpty || composing else { return }
        if let field, let v = Self.value(field), !v.isEmpty { fieldNow = v }
        guard var s = Self.typedStep(keys: typed, composing: composing, before: fieldBefore, after: fieldNow) else { return }
        s.app = typingApp
        add(s, s.note.isEmpty ? nil : s.note)
    }

    /// Plain keys for English. For Chinese, compare the field before and after. If unreadable, leave it empty instead of guessing.
    nonisolated static func typedStep(keys: String, composing: Bool, before: String, after: String?) -> Move.Step? {
        var s = Move.Step(.type, text: keys)
        s.parts = Words.split(keys)
        guard composing else { return keys.isEmpty ? nil : s }
        s.text = ""
        if let after, after != before {
            let head = after.commonPrefix(with: before), rest = after.dropFirst(head.count), old = before.dropFirst(head.count)
            let tail = String(rest.reversed()).commonPrefix(with: String(old.reversed())).count
            s.text = String(rest.dropLast(tail))
        }
        s.parts = Words.split(s.text)
        if s.text.isEmpty { s.note = L("I could not read what you typed. Please fill it in", "無法讀取你輸入的文字，請自行填寫") }
        return s
    }
}
