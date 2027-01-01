import AppKit
import SwiftUI

/// The floating HUD: always on top, on every Space, and it stays when you switch apps
final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    /// Whether typing right now goes into the box
    var typingHere: Bool { isKeyWindow && firstResponder is NSTextView }

    /// Puts the cursor back in the box. If it is already there, leave it, so the text is not all selected
    /// force: wake the whole app when the quiet way fails (avoided normally, as it can leave a full-screen browser)
    func takeTyping(force: Bool = false) {
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if !isKeyWindow {
            if force { NSApp.activate() }
            makeKeyAndOrderFront(nil)
        }
        if !(firstResponder is NSTextView), let field = contentView.flatMap(Self.field) { makeFirstResponder(field) }
    }
    private static func field(in v: NSView) -> NSTextField? {
        if let f = v as? NSTextField, f.isEditable { return f }
        for s in v.subviews { if let f = field(in: s) { return f } }
        return nil
    }

    /// When the height changes, the top stays put, it grows downwards and never leaves the screen
    override func setFrame(_ rect: NSRect, display flag: Bool) {
        var r = rect
        if isVisible, r.size != frame.size {
            r.origin.y = frame.maxY - r.height
            if let v = screen?.visibleFrame { r.origin.y = min(max(r.origin.y, v.minY), v.maxY - r.height) }
        }
        super.setFrame(r, display: flag)
        invalidateShadow()      // The rounded shadow must follow the new height
    }
}

/// The area that drags the HUD. SwiftUI swallows the mouse down, so it is handled here.
struct DragArea: NSViewRepresentable {
    final class Handle: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ v: Handle, context: Context) {}
}

@MainActor
func makeHUD(engine: Engine, home: HomeHandView) -> HUDPanel {
    let panel = HUDPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 300),
                         styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
    panel.title = "Kururuhand"
    panel.isOpaque = false          // No title bar and no traffic lights; HUDView draws the rounded shape
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.appearance = NSAppearance(named: .darkAqua)
    panel.level = .statusBar
    panel.isFloatingPanel = true
    panel.hidesOnDeactivate = false
    panel.isMovableByWindowBackground = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    let host = NSHostingController(rootView: HUDView(engine: engine, home: home))
    host.sizingOptions = .preferredContentSize
    panel.contentViewController = host
    if let screen = NSScreen.main?.visibleFrame {   // Top right, with room for the “working” label above it
        panel.setFrameTopLeftPoint(NSPoint(x: screen.maxX - 360, y: screen.maxY - 62))
    }
    return panel
}

private struct HomeLayer: NSViewRepresentable {
    let view: HomeHandView
    func makeNSView(context: Context) -> HomeHandView { view }
    func updateNSView(_ v: HomeHandView, context: Context) {}
}
/// Where the yellow button is, for the soft hand to aim at
private struct Spot: PreferenceKey {
    static let defaultValue: Engine.Yellow? = nil
    static func reduce(value: inout Engine.Yellow?, nextValue: () -> Engine.Yellow?) { value = nextValue() ?? value }
}
/// The yellow button: the next thing to do
private struct YellowButton: View {
    let name: String, key: String
    var down = false
    let act: () -> Void
    var body: some View {
        Button(action: act) { KeyName(name: name, key: key, color: Color(0x5b4000)) }.buttonStyle(.gold(down: down))
            .background(GeometryReader { g in Color.clear.preference(key: Spot.self, value: .init(rect: g.frame(in: .named("hud")), name: name, key: key)) })
    }
}

struct HUDView: View {
    @ObservedObject var engine: Engine
    @ObservedObject private var store: MoveStore
    @ObservedObject private var desk: Desk
    private let home: HomeHandView
    init(engine: Engine, home: HomeHandView) { self.engine = engine; self.home = home; store = engine.store; desk = engine.desk }

    @FocusState private var typing: Bool
    @AppStorage(HandSize.key) private var handSize = HandSize.medium
    @AppStorage(Steering.jumpyKey) private var jumpy = 0
    @AppStorage(SpeedRange.minKey) private var slowest = SpeedRange.defaultMin
    @AppStorage(SpeedRange.maxKey) private var fastest = SpeedRange.defaultMax

    private enum Page { case empty, line, list, steps, teaching, learned, acting, asking }
    private var page: Page {
        switch engine.phase {
        case .teaching: return .teaching
        case .learned: return .learned
        case .acting: return .acting
        case .asking: return .asking
        case .idle: return desk.move != nil ? .steps : desk.editing ? .list : store.moves.isEmpty ? .empty : .line
        }
    }
    private var line: Line { Line.read(engine.numberInput, store.moves) }
    private var current: Job? { engine.jobs.indices.contains(engine.jobIndex) ? engine.jobs[engine.jobIndex] : nil }
    private var place: String { L("Item \(engine.jobIndex + 1) of \(engine.jobs.count)", "第 \(engine.jobIndex + 1) 項，共 \(engine.jobs.count) 項") }
    private var stuck: Bool { if case .stuck = engine.prompt { return true }; return false }

    /// The two lines at the top. bad = amber
    private var heading: Engine.Headline {
        if engine.phase == .idle, let n = desk.note, page == .list || page == .steps { return .init(title: desk.move?.name ?? L("Edit", "編輯"), sub: n) }
        switch page {
        case .empty:
            return engine.headline ?? .init(title: L("Do it once,\nand I learn it", "你做一次，我便學會"), sub: L("Then give it a number", "做完給它一個號碼"))
        case .line:
            let l = line
            if l.jobs.isEmpty, l.error == nil { return engine.headline ?? .init(title: L("What to do?", "做甚麼？"), sub: L("Type numbers", "輸入號碼和數字")) }
            let n = l.jobs.count
            return .init(title: n == 0 ? L("What to do?", "做甚麼？") : L(n == 1 ? "1 item" : "\(n) items", "\(n) 項"), sub: l.error ?? l.missing ?? L("Press Enter if it looks right", "無誤便按 Enter"), bad: l.error != nil)
        case .list: return .init(title: L("Edit", "編輯"), sub: L("Number and name", "號碼及名稱"))
        case .steps:
            guard let m = desk.move else { return .init(title: "") }
            return .init(title: m.name, sub: m.problem() ?? L("\(m.steps.count) steps", "\(m.steps.count) 步"), bad: m.problem() != nil)
        case .teaching:
            let n = engine.taught.count
            return .init(title: L("Learning", "學習中"), sub: !engine.status.isEmpty ? engine.status : n == 0 ? L("Just do it as usual", "請照常做一次") : L(n == 1 ? "1 step so far" : "\(n) steps so far", "已記下 \(n) 步"))
        case .learned:
            if !engine.status.isEmpty { return .init(title: L("Learned", "學會了"), sub: engine.status, bad: true) }
            let why = engine.draftProblem
            return .init(title: L("Learned", "學會了"), sub: why ?? (engine.draft?.move.slots.isEmpty == false ? L("The yellow part changes", "黃色部分每次不同") : L("Give it a number", "給它一個號碼")), bad: why != nil)
        case .acting:
            if engine.manual { return .init(title: L("You have control", "由你控制"), sub: place) }
            return .init(title: engine.fighting ? L("Tug of war", "角力中") : place, sub: engine.status)
        case .asking: return .init(title: stuck ? L("Stuck", "卡住了") : current?.move.name ?? "", sub: place, bad: stuck)
        }
    }

    var body: some View {
        card
            .overlay { HomeLayer(view: home).allowsHitTesting(false) }
            .overlay(alignment: .topTrailing) { bubble }
            .coordinateSpace(name: "hud")
            .environment(\.colorScheme, .dark)
            .onPreferenceChange(Spot.self) { s in MainActor.assumeIsolated { engine.yellow = s } }
            .onChange(of: engine.pressed) { if let r = engine.pressed?.rect { home.poke(at: CGPoint(x: r.maxX - 78, y: r.minY + 17)) } }
            .onChange(of: engine.focusTick) { typing = true }
            .onChange(of: engine.phase) { desk.menu = nil }
            .overlay(alignment: .topLeading) { if desk.menu != nil { menuPanel.padding(.leading, 9).padding(.top, 33) } }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            grip
            head
            if engine.noPermission { warn }
            content.padding(.horizontal, 14)
        }
        .padding(.bottom, 16)
        .frame(minHeight: engine.pressed.map { $0.rect.maxY + 16 }, alignment: .top)
        .overlay(alignment: .topLeading) {
            // What was just pressed stays a moment, so the soft hand has something to push
            if let y = engine.pressed {
                YellowButton(name: y.name, key: y.key, down: engine.sunk) {}.frame(width: y.rect.width).offset(x: y.rect.minX, y: y.rect.minY)
                    .allowsHitTesting(false).accessibilityHidden(true).transformPreference(Spot.self) { $0 = nil }
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(Color.ink)
        .frame(width: 340)
        .background(DragArea())
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [Color(0x262e44), Color(0x1c2233)], startPoint: .top, endPoint: .bottom))
        }
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color(0xffffff, 0.1)) }
    }
    @ViewBuilder private var content: some View {
        switch page {
        case .empty: empty
        case .line: lineView
        case .list: editList
        case .steps:
            yellow(L("Try it", "試行"), "") { if let m = desk.move { engine.attempt(m) } }.disabled(desk.move?.problem() != nil)
            StepsEditor(desk: desk, store: store).padding(.horizontal, -14)
        case .teaching: teaching
        case .learned: LearnedView(engine: engine, focus: $typing)
        case .acting: acting
        case .asking: asking
        }
    }

    private func yellow(_ name: String, _ key: String, _ act: @escaping () -> Void) -> some View { YellowButton(name: name, key: key, act: act) }

    // MARK: Top

    private var grip: some View {
        HStack(spacing: 2) {
            Button { NSApp.terminate(nil) } label: { icon("xmark") }.disabled(engine.phase == .teaching || engine.phase == .learned).help(L("Close Kururuhand", "關閉 Kururuhand")).accessibilityLabel(L("Close", "關閉"))
            Button { engine.onHide?() } label: { icon("minus") }.help(L("Hide. Click the Dock icon to bring it back", "隱藏。按 Dock 圖示即可重新顯示")).accessibilityLabel(L("Hide", "隱藏"))
            Button { desk.menu = desk.menu == nil ? .main : nil } label: { icon("line.3.horizontal") }
                .background(Color(0xffffff, desk.menu != nil ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 6)).accessibilityLabel(L("Menu", "選單"))
            Spacer(minLength: 0)
        }
        .buttonStyle(Quiet()).foregroundStyle(Color.dim)
        .padding(.leading, 9).padding(.top, 4).frame(height: 32)
    }
    private func icon(_ name: String) -> some View { Image(systemName: name).font(.system(size: 12, weight: .semibold)).frame(width: 24, height: 24) }

    private var head: some View {
        let h = heading
        return VStack(alignment: .leading, spacing: 3) {
            Text(h.title).font(.system(size: 21, weight: .bold)).lineLimit(2)
            Text(h.sub).font(.system(size: 13)).foregroundStyle(h.bad ? Color.amber : .dim).lineLimit(3).fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 196, alignment: .leading)
        .padding(.top, 12).padding(.bottom, 8)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .padding(.leading, 16)
        .overlay(DragArea())
    }
    @ViewBuilder private var bubble: some View {
        if let b = engine.bubble {
            Text(b).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(0x1c2233))
                .padding(.horizontal, 10).padding(.vertical, 3)
                .background(Color.ink, in: RoundedRectangle(cornerRadius: 9))
                .padding(.top, 7).padding(.trailing, 126).allowsHitTesting(false)
        }
    }
    private var warn: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.amber)
                Text(L("Permission needed", "尚欠權限")).frame(maxWidth: .infinity, alignment: .leading)
                Button(L("Open Settings", "開啟設定")) { engine.openPermissions() }
                    .buttonStyle(.plain).fontWeight(.semibold).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.key, in: RoundedRectangle(cornerRadius: 6))
            }
            Text(L("Accessibility and Screen Recording. Then quit and reopen", "開啟「輔助使用」及「螢幕錄製」，然後重新開啟 app")).font(.system(size: 12)).foregroundStyle(Color.dim)
        }
        .font(.system(size: 13)).padding(8).padding(.leading, 4)
        .background(Color(0xf0a429, 0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(0xf0a429, 0.4)))
        .padding(.horizontal, 14).padding(.bottom, 12)
    }

    // MARK: Menu

    private var menuPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch desk.menu {
            case .hand:
                item(L("Hand", "機械手"), back: true) { desk.menu = .main }
                handSettings.padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 8)
            case .keys:
                item(L("Shortcuts", "快捷鍵"), back: true) { desk.menu = .main }
                keyList.padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 6)
            default:
                item(L("Edit", "編輯"), off: engine.phase != .idle || store.moves.isEmpty && desk.gone == nil) { if desk.move != nil { desk.close() } else { desk.startEdit() }; desk.menu = nil }
                item(L("Hand", "機械手")) { desk.menu = .hand }
                item(L("Shortcuts", "快捷鍵")) { desk.menu = .keys }
                Color(0xffffff, 0.1).frame(height: 1).padding(.vertical, 5).padding(.horizontal, 8)
                item(L("Quit", "結束"), off: engine.phase == .teaching || engine.phase == .learned) { NSApp.terminate(nil) }
            }
        }
        .font(.system(size: 13)).foregroundStyle(Color.ink).padding(6).frame(width: desk.menu == .hand ? 270 : 210)
        .background(Color(0x323d58), in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color(0xffffff, 0.08)) }
        .shadow(color: .black.opacity(0.6), radius: 14, y: 10)
        .environment(\.colorScheme, .dark)
    }
    private func item(_ name: String, back: Bool = false, off: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 5) {
                if back { Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold)) }
                Text(name)
                Spacer(minLength: 0)
            }.padding(.vertical, 6)
        }.buttonStyle(Quiet(pad: 10)).disabled(off).opacity(off ? 0.4 : 1)
    }
    private func choice(_ name: String, _ on: Bool, _ wide: CGFloat, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(name).fontWeight(on ? .semibold : .regular).foregroundStyle(on ? Color.night : .ink).frame(minWidth: wide, minHeight: 22)
                .background(on ? Color.ink : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private var handSettings: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                Text(L("Size", "大小")).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(HandSize.allCases, id: \.self) { z in choice(z.name, z == handSize, 36) { handSize = z } }
            }
            Grid(horizontalSpacing: 10, verticalSpacing: 9) {
                // Each pushes the other, so the slowest is never faster than the fastest
                slider(L("Slowest", "最慢"), Binding(get: { slowest }, set: { slowest = $0.rounded(); fastest = max(fastest, slowest) }))
                slider(L("Fastest", "最快"), Binding(get: { fastest }, set: { fastest = $0.rounded(); slowest = min(slowest, fastest) }))
                slider(L("Pull", "拉力"), Binding(get: { engine.pullStrength }, set: { engine.pullStrength = $0.rounded() }))
            }
            HStack(spacing: 0) {
                Text(L("Jumpy", "驚弓之鳥")).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(0..<4, id: \.self) { n in choice("\(n)", n == jumpy, 26) { jumpy = n }.accessibilityLabel(L("Jumpy \(n)", "驚弓之鳥 \(n)")) }
            }.help(L("0 off, 1 dodges now and then, 2 often, 3 flies wild. Clicks are just as accurate", "0 關閉，1 偶爾閃避，2 經常閃避，3 四處亂飛。點擊位置同樣準確"))
        }
    }
    private func slider(_ name: String, _ v: Binding<Double>) -> some View {
        GridRow {
            Text(name).gridColumnAlignment(.leading)
            Slider(value: v, in: 1...10).controlSize(.small).tint(Color.dim).accessibilityLabel(name)
            Text("\(Int(v.wrappedValue))").monospacedDigit().frame(width: 18)
        }
    }
    private var keyList: some View {
        let all = [("Enter", L("Start", "開始")), ("⌥T", L("Teach / done", "教一次／完成")), ("⌥M", L("Manual / give back", "手動控制／交還")), ("⌥K", L("Go to the box", "前往輸入欄")), ("Esc", L("Stop", "停止"))]
        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
            ForEach(all, id: \.0) { k in GridRow { Cap(k.0); Text(k.1).lineLimit(1) } }
        }.font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Waiting for a line

    private var empty: some View {
        VStack(alignment: .leading, spacing: 0) {
            yellow(L("Teach the first one", "教第一件事"), "⌥T") { engine.onNip?(); engine.startTeaching() }
            recover
            trouble
        }
    }
    @ViewBuilder private var recover: some View {
        if let d = engine.discarded {
            Button(L("Get the last one back (\(d.move.steps.count) steps)", "取回剛才那次（\(d.move.steps.count) 步）")) { engine.recoverTaught() }
                .buttonStyle(.plain).font(.system(size: 13)).underline().foregroundStyle(Color.dim).padding(.top, 12).padding(.leading, 2)
        }
    }
    @ViewBuilder private var trouble: some View {
        if let t = store.trouble { Text(t).font(.system(size: 12)).foregroundStyle(Color.amber).fixedSize(horizontal: false, vertical: true).padding(.top, 10) }
    }

    private var lineView: some View {
        let l = line, idle = l.jobs.isEmpty && l.error == nil
        return VStack(alignment: .leading, spacing: 0) {
            TextField(L("Numbers", "號碼"), text: $engine.numberInput, prompt: (Text(L("e.g. ", "例如 ")).font(.system(size: 17)) + Text(example).font(.system(size: 17, design: .monospaced))).foregroundStyle(Color(0x8b96ae)))
                .font(.system(size: 18, weight: .semibold, design: .monospaced))
                .focused($typing).onSubmit { engine.submit() }
                .modifier(Box(on: typing, bad: l.error != nil))
                .padding(.bottom, 10)
            if idle {
                Capped(most: 250) { VStack(spacing: 0) { ForEach(store.moves) { row($0) } } }.padding(.bottom, 12)
                Button { engine.onNip?(); engine.startTeaching() } label: { KeyName(name: L("Teach another", "教新的"), key: "⌥T", color: Color(0xc3cbdc)) }.buttonStyle(KeyButton()).fontWeight(.semibold)
                recover
                trouble
            } else {
                yellow(L("Start", "開始"), "Enter") { engine.submit() }.disabled(!l.ready)
                if !l.jobs.isEmpty {
                    Capped(most: 230) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(l.jobs) { j in
                                HStack(alignment: .firstTextBaseline, spacing: 0) {
                                    Text(j.move.number.map(String.init) ?? "").foregroundStyle(Color.dim).frame(minWidth: 26, alignment: .leading)
                                    ItemWords(job: j)
                                }.padding(.vertical, 5)
                            }
                        }.font(.system(size: 15)).padding(.horizontal, 2)
                    }.padding(.top, 14)
                }
            }
        }
    }
    /// Made from what was taught, so it always works
    private var example: String {
        let all = store.moves.filter { $0.number != nil }.prefix(2).flatMap { m in ["\(m.number!)"] + m.slots }.joined(separator: " ")
        return all.count > 16 ? String(store.moves.first?.number ?? 1) : all
    }
    private func row(_ m: Move) -> some View {
        Button {
            guard let n = m.number else { desk.startEdit(); return }
            engine.onNip?()
            engine.numberInput = m.slots.isEmpty ? "\(n)" : "\(n) "
            engine.focusInput()
        } label: {
            HStack(spacing: 0) {
                Text(m.number.map(String.init) ?? "–").font(.system(size: 15, weight: .bold)).frame(minWidth: 26, alignment: .leading)
                Text(m.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if !m.slots.isEmpty { Text(m.slots.contains(where: Words.isNumber) ? L("number", "數字") : L("text", "文字")).font(.system(size: 13)).foregroundStyle(Color.dim) }
            }.padding(.vertical, 8).padding(.horizontal, 4)
        }.buttonStyle(Quiet())
    }

    private var editList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capped(most: 330) {
                VStack(spacing: 0) {
                    ForEach(store.moves) { m in
                        EditRow(move: m, rename: { desk.rename(m, to: $0, store) }, renumber: { desk.renumber(m, to: $0, store) },
                                steps: { desk.open(store.moves.first { $0.id == m.id } ?? m) }, delete: { desk.delete(m, store) })
                    }
                }
            }
            if let g = desk.gone {
                HStack {
                    Text(L("Deleted “\(g.move.name)”", "已刪除「\(g.move.name)」")).lineLimit(1)
                    Spacer()
                    Button(L("Undo", "復原")) { desk.undelete(store) }.buttonStyle(.plain).fontWeight(.semibold).padding(.horizontal, 10).padding(.vertical, 4).background(Color.key, in: RoundedRectangle(cornerRadius: 6))
                }.font(.system(size: 13)).padding(.vertical, 7).padding(.leading, 12).padding(.trailing, 8).background(Color.well, in: RoundedRectangle(cornerRadius: 9)).padding(.top, 8)
            }
            Button(L("Done", "完成")) { desk.endEdit() }.buttonStyle(KeyButton()).fontWeight(.semibold).padding(.top, 12)
        }
    }

    // MARK: Teaching

    private var teaching: some View {
        VStack(alignment: .leading, spacing: 0) {
            if engine.taught.isEmpty { Text(L("Click or type in any app", "到任何 app 點擊或輸入")).foregroundStyle(Color.dim).padding(.vertical, 6).padding(.leading, 2) }
            ForEach(engine.taught.suffix(6)) { s in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).frame(width: 26, alignment: .leading)
                    Text(s.title).lineLimit(2)
                }.padding(.vertical, 6).padding(.leading, 2)
            }
            yellow(L("Done", "完成"), "⌥T") { engine.endTeaching() }.disabled(engine.taught.isEmpty).padding(.top, 8)
            HStack {
                Text(L("Passwords are never saved", "不會記錄密碼")).foregroundStyle(Color.dim)
                Spacer()
                Button(L("Discard", "捨棄")) { engine.endTeaching(keep: false) }.buttonStyle(Pill())
            }.font(.system(size: 13)).padding(.top, 12).padding(.horizontal, 2)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Working

    private var acting: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: engine.jobs.count > 20 ? 2 : 6) {
                ForEach(engine.jobs) { j in RoundedRectangle(cornerRadius: 3).fill(j.id <= engine.jobIndex ? Color.lamp : .white.opacity(0.12)).frame(height: 8) }
            }.padding(.bottom, 12)
            ScrollViewReader { s in
                Capped(most: 250) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(engine.jobs) { j in
                            let now = j.id == engine.jobIndex, past = j.id < engine.jobIndex
                            HStack(alignment: .firstTextBaseline, spacing: 0) {
                                Image(systemName: past ? "checkmark" : now ? "chevron.right" : "circle.fill").font(.system(size: past || now ? 11 : 4, weight: .semibold)).frame(width: 26, alignment: .leading)
                                ItemWords(job: j, plain: past)
                            }.fontWeight(now ? .semibold : .regular).foregroundStyle(now ? Color.ink : .dim).padding(.vertical, 6).padding(.leading, 2).id(j.id)
                        }
                    }
                }.onChange(of: engine.jobIndex) { withAnimation { s.scrollTo(engine.jobIndex, anchor: .center) } }
            }
            if engine.manual { yellow(L("Give it back", "交還機械手"), "⌥M") { engine.toggleManual() }.padding(.top, 10) } else {
                HStack(spacing: 16) { hintKey("Esc", L("Stop", "停止")); hintKey("⌥M", L("Manual", "手動控制")) }.frame(maxWidth: .infinity).padding(.top, 14)
            }
        }
    }
    private func hintKey(_ k: String, _ v: String) -> some View {
        HStack(spacing: 5) { Cap(k); Text(v).foregroundStyle(Color.dim) }.font(.system(size: 12))
    }

    private var asking: some View {
        let needs: Bool = { if case .answer = engine.prompt { return true }; return false }()
        let hint = needs ? L("Type the answer", "輸入答案") : stuck ? L("Enter to try again", "按 Enter 重試") : L("Enter to go on", "按 Enter 繼續")
        let yes: String = { if stuck { return L("Try again", "重試") }
            switch engine.prompt { case .confirm: return L("Click it", "點擊"); case .answer: return L("Use this", "使用這個"); default: return L("Done, go on", "已完成，繼續") } }()
        return VStack(alignment: .leading, spacing: 10) {
            Text(engine.status).font(.system(size: 15, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            TextField(hint, text: $engine.numberInput, prompt: Text(hint).foregroundStyle(Color(0x8b96ae)))
                .font(.system(size: 16, weight: .semibold)).focused($typing).onSubmit { engine.submit() }.modifier(Box(on: typing, bad: false))
            yellow(yes, "Enter") { engine.submit() }.disabled(needs && engine.numberInput.trimmingCharacters(in: .whitespaces).isEmpty)
            HStack(spacing: 10) {
                if stuck { Button(L("I did it", "我已自行完成")) { engine.answerPrompt(MoveRunner.skip) }.help(L("Skips this step and goes on with the next", "略過此步，由下一步繼續")) }
                Button(L("Stop", "停止")) { engine.stop() }
            }.buttonStyle(KeyButton())
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One item of the line, with today's values in yellow
    private struct ItemWords: View {
        let job: Job
        var plain = false
        var body: some View {
            job.words.reduce(Text("")) { t, w in
                t + (w.varies ? Text(w.text ?? "？").bold().foregroundColor(w.text == nil ? .amber : plain ? nil : .gold) : Text(w.text ?? ""))
            }.lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Just learned: tap the words that change, give it a number and a name
private struct LearnedView: View {
    @ObservedObject var engine: Engine
    var focus: FocusState<Bool>.Binding
    @FocusState private var naming: Bool

    private func bind(_ f: WritableKeyPath<Draft, String>) -> Binding<String> {
        Binding(get: { engine.draft?[keyPath: f] ?? "" }, set: { engine.draft?[keyPath: f] = $0 })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capped(most: 280) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(engine.draft?.move.steps ?? []) { s in
                        Group {
                            if s.kind == .type, s.text.isEmpty || !s.note.isEmpty {
                                TextField(s.note, text: Binding(get: { s.text }, set: { v in change(s.id) { $0.retype(v) } })).modifier(Field(bad: s.text.isEmpty))
                            } else if s.kind == .type {
                                HStack(alignment: .firstTextBaseline, spacing: 8) { Text(L("Type", "輸入")); WordPicker(parts: s.parts ?? []) { i in change(s.id) { $0.parts?[i].varies.toggle() } } }
                            } else { Text(s.title).lineLimit(2) }
                        }.frame(minHeight: 30, alignment: .leading).padding(.vertical, 4)
                    }
                }.padding(.horizontal, 2)
            }
            HStack(alignment: .top, spacing: 10) {
                label(L("Number", "號碼")) {
                    TextField("", text: bind(\.number)).font(.system(size: 18, weight: .semibold)).focused(focus).onSubmit { engine.saveDraft() }
                        .modifier(Box(on: focus.wrappedValue, bad: engine.draftProblem != nil)).accessibilityLabel(L("Number", "號碼"))
                }.frame(width: 76)
                label(L("Name", "名稱")) {
                    TextField("", text: bind(\.name)).font(.system(size: 16, weight: .semibold)).focused($naming).onSubmit { engine.saveDraft() }
                        .modifier(Box(on: naming, bad: false)).accessibilityLabel(L("Name", "名稱"))
                }
            }.padding(.top, 10).padding(.bottom, 12)
            YellowButton(name: L("Save", "儲存"), key: "Enter") { engine.saveDraft() }
                .disabled(engine.draftProblem != nil || engine.draft?.name.trimmingCharacters(in: .whitespaces).isEmpty != false)
        }
    }
    private func label(_ name: String, @ViewBuilder _ field: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(name).font(.system(size: 12)).foregroundStyle(Color.dim); field() }
    }
    private func change(_ id: UUID, _ f: (inout Move.Step) -> Void) {
        guard let i = engine.draft?.move.steps.firstIndex(where: { $0.id == id }) else { return }
        f(&engine.draft!.move.steps[i])
    }
}
