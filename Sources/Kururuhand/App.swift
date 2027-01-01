import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

@main
struct KururuhandMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var engine: Engine!
    private var panel: HUDPanel!
    private var hand: HandOverlay?
    private let hotKeys = HotKeys()
    private var phaseWatch: AnyCancellable?
    private var moveWatch: AnyCancellable?
    private var escMonitors: [Any] = []
    private var focusTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        engine = Engine()
        let art = Bundle.main.resourceURL.flatMap { HandParts(folder: $0.appendingPathComponent("Rig")) }
        let home = HomeHandView(art: art)
        panel = makeHUD(engine: engine, home: home)
        if let p = UserDefaults.standard.array(forKey: "hudTopLeft") as? [Double], p.count == 2,       // Where it was last time, ignored if that display is gone
           NSScreen.screens.contains(where: { $0.visibleFrame.insetBy(dx: 0, dy: -1).contains(CGPoint(x: p[0] + 170, y: p[1] - 30)) }) {
            panel.setFrameTopLeftPoint(NSPoint(x: p[0], y: p[1]))
        }
        panel.orderFrontRegardless()
        moveWatch = NotificationCenter.default.publisher(for: NSWindow.didMoveNotification, object: panel).sink { [weak self] _ in
            guard let f = self?.panel.frame else { return }
            UserDefaults.standard.set([f.minX, f.maxY], forKey: "hudTopLeft")
        }
        engine.onHide = { [weak self] in self?.hideHUD() }
        if let art { hand = HandOverlay(engine: engine, art: art, hud: panel, home: home) }
        engine.onWantsFocus = { [weak self] in
            self?.holdFocus()
        }

        // While the hand works the HUD ignores clicks, so a button underneath can still be pressed (Esc stops)
        // In manual mode it takes clicks again, for the “give it back” button
        phaseWatch = engine.$phase.combineLatest(engine.$manual).sink { [weak self] p, manual in self?.panel.ignoresMouseEvents = p.handWorks && !manual }
        NSApp.mainMenu = editMenu()

        bindKeys()

        // Plain Esc stops the hand (key events from other apps need the Accessibility permission)
        let onEsc: (NSEvent) -> Void = { [weak self] e in
            guard e.keyCode == UInt16(kVK_Escape) else { return }
            MainActor.assumeIsolated {
                // Esc in another app is only ours while something is going on
                guard let engine = self?.engine, [.teaching, .acting, .asking].contains(engine.phase) else { return }
                engine.stop()
            }
        }
        let onKey: (NSEvent) -> NSEvent? = { [weak self] e in
            MainActor.assumeIsolated {
                guard let engine = self?.engine else { return e }
                guard e.keyCode == UInt16(kVK_Escape), (e.window == nil || e.window === self?.panel),
                      (self?.panel.firstResponder as? NSTextView)?.hasMarkedText() != true else { return e }      // Leave Esc to the input method while composing
                if !engine.desk.back() { engine.stop() }
                return nil
            }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: onEsc) { escMonitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: onKey) {
            escMonitors.append(l)
        }

        engine.checkPermissions()
        Task.detached(priority: .utility) { ScreenReader.warmUp() }
    }

    /// Registers both the ⌥ and the ⌃⌥ set
    private func bindKeys() {
        let e = engine!, acts: [Int: @MainActor () -> Void] = [
            kVK_ANSI_M: { e.toggleManual() }, kVK_ANSI_K: { if e.phase.canType { e.focusInput() } }, kVK_ANSI_T: { e.toggleTeaching() },
        ]
        for (code, act) in acts { for m in [optionKey, controlKey | optionKey] { hotKeys.add(code, m) { Task { @MainActor in act() } } } }
        hotKeys.add(kVK_Escape, controlKey) { Task { @MainActor in e.stop() } }
    }

    @objc private func hideHUD() {
        focusTask?.cancel()
        panel.orderOut(nil)
    }
    @objc private func showHUD() { panel.makeKeyAndOrderFront(nil) }
    /// A click on the Dock icon
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { showHUD(); return false }

    /// After a click the page may wake up late and steal the focus, or the box may not be drawn yet.
    /// So watch for 1.5 seconds and take the focus back. Let go as soon as the hand starts, so pasting still works.
    private func holdFocus() {
        focusTask?.cancel()
        focusTask = Task { [weak self] in
            var misses = 0
            for _ in 0..<30 {
                guard let self, !Task.isCancelled, engine.phase.canType || engine.phase == .learned else { return }
                if panel.typingHere { misses = 0 } else { misses += 1; panel.takeTyping(force: misses > 3) }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
    }

    /// Even an app without a menu bar needs an Edit menu for ⌘C / ⌘V / ⌘Z
    private func editMenu() -> NSMenu {
        let edit = NSMenu(title: L("Edit", "編輯"))
        edit.addItem(withTitle: L("Undo", "還原"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L("Cut", "剪下"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Copy", "拷貝"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Paste", "貼上"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Select All", "全選"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu()
        let own = NSMenu()                       // The first one is the app menu
        own.addItem(withTitle: L("Show HUD", "顯示 HUD"), action: #selector(showHUD), keyEquivalent: "0").target = self
        own.addItem(withTitle: L("Hide HUD", "隱藏 HUD"), action: #selector(hideHUD), keyEquivalent: "m").target = self
        own.addItem(.separator())
        own.addItem(withTitle: L("Quit Kururuhand", "結束 Kururuhand"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let first = NSMenuItem()
        first.submenu = own
        main.addItem(first)
        let item = NSMenuItem()
        item.submenu = edit
        main.addItem(item)
        return main
    }
}
