import AppKit
import ApplicationServices
import QuartzCore

/// What the app is doing, and everything that moves the cursor. Every movement goes through pull() (the tug of war).
/// Teaching and performing are in MoveEngine.swift.
@MainActor
final class Engine: ObservableObject {
    enum Phase { case idle
        case teaching                    // Watching you do it once
        case learned                     // Waiting for a number and a name
        case acting                      // The hand is working
        case asking                      // The hand waits for you
        var canType: Bool { self == .idle || self == .asking }
        var handWorks: Bool { self == .acting }
    }
    struct Headline: Equatable { var title: String, sub = "", bad = false }

    @Published var phase: Phase = .idle
    @Published var manual = false                    // Taken over by the user
    @Published var fighting = false                  // Somebody is pushing the trackpad
    @Published var status = ""                       // The current step, or the question
    @Published var numberInput = "" { didSet { if numberInput != oldValue, !numberInput.isEmpty { headline = nil } } }
    @Published var headline: Headline?               // How the last thing ended. Gone as soon as you type
    @Published private(set) var focusTick = 0        // Every change puts the keyboard back in the box
    @Published var bubble: String?                   // What the hand is saying
    @Published private(set) var noPermission = false
    @Published var pullStrength = Settings.pull { didSet { UserDefaults.standard.set(pullStrength, forKey: Settings.pullKey) } }
    let desk = Desk()

    // Only for drawing the hand. Does not affect where or when it clicks
    var tool = HandTool.fingers
    var aim: CGRect?                                 // Aiming frame
    var onPress: (() -> Void)?                       // The moment of a real click, so the claw can close
    var onNip: (() -> Void)?                         // A small HUD button was pressed, so the hand pinches
    var toolReady: ((HandTool) -> Bool)?             // Whether that tool is out. The click waits for it, but not for long

    /// The yellow button on the HUD. It is gone as soon as it is used, so a copy stays for the soft hand to press
    struct Yellow: Equatable { var rect: CGRect, name: String, key: String }
    var yellow: Yellow?
    @Published private(set) var pressed: Yellow?
    @Published private(set) var sunk = false
    private var pressing: Task<Void, Never>?

    var onWantsFocus: (() -> Void)?
    var onHide: (() -> Void)?

    // MoveEngine.swift
    let store: MoveStore
    @Published var jobs: [Job] = []                  // What is being done, in order
    @Published var jobIndex = 0
    @Published var prompt: MoveRunner.Prompt?
    @Published var taught: [Move.Step] = []          // Steps recorded so far while teaching
    @Published var draft: Draft?                     // Just learned, not saved yet
    @Published var discarded: Draft?                 // Thrown away, but can still come back
    var teacher: Teacher?
    var reply: String?

    let mouse: Mouse
    var lastClick: CGPoint?
    private let awake = KeepAwake()
    private var job: Task<Void, Never>?
    private var token = UUID()
    private var page: NSRunningApplication?          // The app you used last
    private var watcher: NSObjectProtocol?

    init(mouse: Mouse = Mouse(), store: MoveStore? = nil) {
        self.mouse = mouse
        self.store = store ?? MoveStore()
        // Remember the app used last and switch back to it before working
        let mine = ProcessInfo.processInfo.processIdentifier
        page = NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == mine ? nil : $0 }
        watcher = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
                guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.processIdentifier != mine else { return }
                MainActor.assumeIsolated {
                    self?.page = app
                    if self?.noPermission == true { self?.noPermission = !Self.permitted }
                }
            }
    }

    // MARK: Permissions

    static var permitted: Bool {
        #if DEBUG
        if ScreenReader.fake != nil { return true }
        #endif
        return AXIsProcessTrusted() && CGPreflightScreenCaptureAccess()
    }
    func checkPermissions() {
        let ax = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        let sc = CGPreflightScreenCaptureAccess()
        if !sc { _ = CGRequestScreenCaptureAccess() }
        noPermission = !ax || !sc
    }
    func openPermissions() {
        let page = AXIsProcessTrusted() ? "Privacy_ScreenCapture" : "Privacy_Accessibility"
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + page) { NSWorkspace.shared.open(u) }
    }

    // MARK: Buttons and shortcuts

    /// Called just before the yellow button does its work, by click or by key. Only for show; the work does not wait
    func pressYellow() {
        guard let yellow, HandSize.current != .off, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        pressing?.cancel()
        sunk = false
        pressed = yellow
        pressing = Task { [weak self] in
            for (wait, down) in [(175, true), (85, false)] {
                try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000)
                if Task.isCancelled { return }
                self?.sunk = down
            }
            self?.pressed = nil
        }
    }

    /// No trackpad needed: brings the HUD back with the cursor in the box
    func focusInput() {
        onWantsFocus?()
        focusTick += 1
    }

    /// Enter
    func submit() {
        switch phase {
        case .asking: answerPrompt(numberInput)
        case .idle where desk.move == nil && !desk.editing:
            let line = Line.read(numberInput, store.moves)
            if line.ready { perform(line.jobs) }
        default: break
        }
    }

    func toggleManual() {
        guard phase == .acting else { return }
        if manual { pressYellow() }
        manual.toggle()
    }

    /// Esc
    func stop() {
        switch phase {
        case .idle: numberInput = ""; headline = nil
        case .teaching: endTeaching(keep: false)
        case .learned: discardDraft()
        case .acting, .asking:
            job?.cancel()
            finish(.init(title: L("Stopped", "已停止"), sub: jobs.count > 1 ? L("\(jobIndex) of \(jobs.count) done", "已完成 \(jobIndex) 項，共 \(jobs.count) 項") : ""))
        }
    }

    // MARK: The job

    func begin(_ work: @escaping @MainActor () async throws -> Headline) {
        job?.cancel()
        let t = UUID()
        token = t
        headline = nil
        discarded = nil
        tool = .fingers
        aim = nil
        manual = false
        lastClick = nil
        phase = .acting
        awake.set(true)
        job = Task { [self] in
            var end: Headline?
            do { end = try await work() }
            catch is CancellationError {}
            catch { end = .init(title: L("Stuck", "卡住了"), sub: error.localizedDescription, bad: true) }
            if token == t { finish(end) }
        }
    }

    private func finish(_ h: Headline?) {
        job = nil
        token = UUID()
        phase = .idle
        tool = .fingers
        aim = nil
        prompt = nil
        reply = nil
        jobs = []
        jobIndex = 0
        status = ""
        numberInput = ""
        headline = h
        manual = false
        fighting = false
        awake.set(false)
        focusInput()
    }

    /// Back to the app you used last, so the first click reaches it and ⌘V pastes in the right place
    func focusPage() async throws {
        #if DEBUG
        if ScreenReader.fake != nil { return }
        #endif
        guard let page, !page.isTerminated else { return }
        NSApp.yieldActivation(to: page)
        page.activate()
        try await Task.sleep(nanoseconds: 250_000_000)
    }

    // MARK: Working with the cursor

    /// Brings a tool out and goes there. The hammer and the stamp must be out before they strike
    func reach(_ p: CGPoint, with t: HandTool) async throws {
        tool = t
        try await pull(to: p)
        guard t != .fingers, let toolReady else { return }
        let end = CACurrentMediaTime() + 1.5
        while !toolReady(t), CACurrentMediaTime() < end { try await Task.sleep(nanoseconds: 16_000_000) }
        // You may have pushed the cursor while the tool came out
        if hypot(mouse.location.x - p.x, mouse.location.y - p.y) > 2.5 { try await pull(to: p) }
    }

    func click(_ p: CGPoint, double: Bool) async throws {
        try Task.checkCancellation()
        onPress?()
        aim = nil
        await mouse.click(at: p, count: 1)
        if double { await mouse.click(at: p, count: 2) }
        lastClick = p
        tool = .fingers
        try await Task.sleep(nanoseconds: 300_000_000)       // Give the page time to react
    }

    /// Waits until the page stops moving, at most about a second
    func settle() async throws {
        var old = try await ScreenReader.capture()
        for _ in 0..<7 {
            try await Task.sleep(nanoseconds: 120_000_000)
            let new = try await ScreenReader.capture()
            if ScreenReader.changed(new.bounds, old, new, over: 0.0005) != true { return }
            old = new
        }
    }

    private func waitWhileManual() async throws {
        try Task.checkCancellation()
        while manual { try await Task.sleep(nanoseconds: 50_000_000) }
    }

    /// The heart of the tug of war: every 8 ms, see where the cursor really is (including any push) and pull it one step towards the target.
    /// Steering chooses the path. Pushing faster wins for a while, but the pull keeps growing. Esc / ⌥M lets go at once.
    func pull(to target: CGPoint) async throws {
        var settled = 0
        var last = CACurrentMediaTime()
        var expected: CGPoint?
        var prev = mouse.location
        var push = CGVector.zero
        var steering = Steering()                        // A new path every time
        steering.jumpy = Steering.jumpyNow
        steering.speeds = SpeedRange.current
        var before: CGPoint?                             // Where it was put two steps ago
        var rng = SystemRandomNumberGenerator()
        let bounds = CGDisplayBounds(CGMainDisplayID())
        var lastPush = 0.0

        while true {
            if manual { try await waitWhileManual(); expected = nil; last = CACurrentMediaTime() }
            try Task.checkCancellation()

            let now = CACurrentMediaTime()
            let dt = min(now - last, 0.05)
            last = now
            let cur = mouse.location

            // Detecting a push: the cursor is not where it was put, and it is not just a late update
            // Exactly at the previous position = the system lagged one frame, nobody pushed
            let late = before.map { hypot(cur.x - $0.x, cur.y - $0.y) < 1.5 } ?? false
            if let e = expected, !late, hypot(cur.x - e.x, cur.y - e.y) > 3, hypot(cur.x - prev.x, cur.y - prev.y) > 0.5 {
                lastPush = now
                push = CGVector(dx: cur.x - e.x, dy: cur.y - e.y)
            }
            prev = cur
            let isFighting = now - lastPush < 0.6
            if fighting != isFighting { fighting = isFighting }

            let dist = hypot(target.x - cur.x, target.y - cur.y)
            if Steering.reached(dist, fighting: isFighting) {
                settled += 1
                if settled >= 4 {
                    if fighting { fighting = false; mouse.move(to: target) }
                    return
                }
            } else {
                settled = 0
            }

            let next = steering.next(from: cur, to: target, push: push, fighting: isFighting,
                                     strength: pullStrength, dt: dt, bounds: bounds, using: &rng)
            mouse.move(to: next)
            before = expected
            expected = next
            try await Task.sleep(nanoseconds: 8_000_000)
        }
    }
}
