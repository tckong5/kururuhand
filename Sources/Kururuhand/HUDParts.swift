import SwiftUI

extension Color {
    init(_ rgb: Int, _ a: Double = 1) {
        self.init(.sRGB, red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255, opacity: a)
    }
    static let ink = Color(0xeef1f7), dim = Color(0xa3adc2), key = Color(0x3a4767), lamp = Color(0xee5536), night = Color(0x1c2233)
    static let gold = Color(0xffc916), well = Color(0x131826), hair = Color(0xffffff, 0.08), amber = Color(0xffb84d)
}

/// A key, as drawn on a keyboard
struct Cap: View {
    let name: String
    init(_ n: String) { name = n }
    var body: some View {
        Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.ink).padding(.horizontal, 7).padding(.vertical, 2)
            .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
    }
}
/// The words on a big button and its key
struct KeyName: View {
    let name: String, key: String, color: Color
    var body: some View {
        HStack(spacing: 8) { Text(name); if !key.isEmpty { Text(key).font(.system(size: 12, weight: .medium)).foregroundStyle(color) } }
    }
}
/// The frame of a big text box
struct Box: ViewModifier {
    let on: Bool, bad: Bool
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).padding(.horizontal, 14).frame(height: 46)
            .background(Color.well, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(bad ? Color(0xf0a429) : on ? Color(0x8fc4ff) : .white.opacity(0.12), lineWidth: on || bad ? 2 : 1))
    }
}
/// The words that were typed. Yellow = different every time; tap to change
struct WordPicker: View {
    let parts: [Words.Part], tap: (Int) -> Void
    var body: some View {
        Wrap {
            ForEach(Array(parts.enumerated()).filter { !$0.element.blank }, id: \.offset) { i, p in
                Button { tap(i) } label: {
                    Text(p.text).font(.system(size: 15, weight: p.varies ? .bold : .regular)).foregroundStyle(p.varies ? Color(0x231800) : .ink).lineLimit(1).truncationMode(.middle).frame(maxWidth: 220)
                        .fixedSize().padding(.horizontal, 10).frame(height: 30)
                        .background(p.varies ? Color.gold : Color(0xffffff, 0.07), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(p.varies ? .isSelected : []).help(L("Yellow = different every time", "黃色＝每次不同"))
            }
        }
    }
}

/// A list that can be reordered: drag the handle, or focus it and use the arrow keys
struct Reorder<T: Identifiable, Row: View>: View {
    let items: [T], height: CGFloat
    var begin: () -> Void = {}
    let done: ([T]) -> Void
    @ViewBuilder let row: (T, AnyView) -> Row
    @State private var drag: (id: T.ID, from: Int, dy: CGFloat)?

    private var to: Int { drag.map { max(0, min(items.count - 1, $0.from + Int(($0.dy / height).rounded()))) } ?? 0 }
    private func shift(_ i: Int) -> CGFloat {
        guard let d = drag else { return 0 }
        if i == d.from { return d.dy }
        return i > d.from && i <= to ? -height : i < d.from && i >= to ? height : 0
    }
    private func move(_ a: Int, _ b: Int) {
        guard a != b, items.indices.contains(b) else { return }
        var new = items
        new.insert(new.remove(at: a), at: b)
        done(new)
    }
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                let up = drag?.id == it.id
                row(it, AnyView(handle(i, it.id)))
                    .background(up ? Color(0x2f3a57) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(alignment: .top) { Color.hair.frame(height: 1) }
                    .offset(y: shift(i)).zIndex(up ? 1 : 0)
                    .animation(up ? nil : .easeOut(duration: 0.12), value: to)
            }
        }
    }
    private func handle(_ i: Int, _ id: T.ID) -> some View {
        Image(systemName: "line.3.horizontal").font(.system(size: 13)).foregroundStyle(Color.dim).frame(width: 28, height: 30).contentShape(Rectangle())
            .focusable()
            .onKeyPress(.upArrow) { move(i, i - 1); return .handled }
            .onKeyPress(.downArrow) { move(i, i + 1); return .handled }
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { g in
                    if drag == nil { begin(); drag = (id, i, 0) }
                    drag?.dy = g.translation.height
                }
                .onEnded { _ in
                    let a = drag?.from ?? i, b = to
                    drag = nil
                    move(a, b)
                })
            .accessibilityLabel(L("Drag to reorder, or use the up and down keys", "拖曳以更改次序，或使用上下鍵"))
            .accessibilityAdjustableAction { move(i, $0 == .increment ? i - 1 : i + 1) }
    }
}

private struct Tall: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
/// Scrolls once taller than most, so the HUD does not keep growing
struct Capped<C: View>: View {
    let most: CGFloat
    @ViewBuilder let content: C
    @State private var tall: CGFloat = 0
    var body: some View {
        ScrollView {
            content.background(GeometryReader { g in Color.clear.preference(key: Tall.self, value: g.size.height) })
        }
        .scrollDisabled(tall <= most).scrollIndicators(tall > most ? .automatic : .never)
        .frame(height: min(most, tall))
        .onPreferenceChange(Tall.self) { h in MainActor.assumeIsolated { tall = h } }
    }
}

/// Lays items out in a row and wraps when there is no room
struct Wrap: Layout {
    var gap: CGFloat = 6
    private func place(_ w: CGFloat, _ views: Subviews) -> (size: CGSize, at: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, at: [CGPoint] = []
        for v in views {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > w { x = 0; y += line + gap; line = 0 }
            at.append(CGPoint(x: x, y: y))
            x += s.width + gap
            line = max(line, s.height)
        }
        return (CGSize(width: w, height: y + line), at)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? 300, subviews).size }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, place(b.width, subviews).at) { v.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
    }
}

/// A dark text field
struct Field: ViewModifier {
    var bad = false
    @FocusState private var on: Bool
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).focused($on).padding(.horizontal, 9).frame(height: 32)
            .background(Color.well, in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(on ? Color(0x8fc4ff) : bad ? Color(0xf0a429) : Color(0xffffff, 0.12), lineWidth: on ? 2 : 1) }
    }
}

/// One row while editing the list: number, name, steps, delete
struct EditRow: View {
    let move: Move
    let rename: (String) -> Void, renumber: (String) -> Void, steps: () -> Void, delete: () -> Void
    @State private var number = ""
    @State private var name = ""
    @FocusState private var on: Int?
    var body: some View {
        HStack(spacing: 6) {
            TextField(L("No.", "號碼"), text: $number).focused($on, equals: 0).modifier(Field()).frame(width: 52).onSubmit { on = nil }
            TextField(L("Name", "名稱"), text: $name).focused($on, equals: 1).modifier(Field()).onSubmit { on = nil }
            Button(L("Steps", "步驟")) { save(); steps() }.font(.system(size: 13)).buttonStyle(Quiet(pad: 9, tall: 30))
            Button(action: delete) { Image(systemName: "trash").font(.system(size: 13)).frame(width: 28, height: 30) }
                .buttonStyle(Quiet(hot: true)).foregroundStyle(Color.dim).accessibilityLabel(L("Delete \(move.name)", "刪除 \(move.name)"))
        }
        .frame(height: 42)
        .onAppear { reset() }
        .onChange(of: move) { reset() }
        .onChange(of: on) { save() }
        .onDisappear { save() }
    }
    private func reset() { number = move.number.map(String.init) ?? ""; name = move.name }
    private func save() {
        if name != move.name { rename(name) }
        if number != move.number.map(String.init) ?? "" { renumber(number) }
        if on == nil { reset() }
    }
}

/// A small button without a background that lights up on hover
struct Quiet: ButtonStyle {
    var pad = 0.0, tall: CGFloat?, hot = false
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.padding(.horizontal, pad).frame(height: tall)
            .background(over ? (hot ? Color(0xee5536, 0.3) : Color(0xffffff, 0.09)) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle()).onHover { over = $0 }
    }
}

/// A small choice button
struct Pill: ButtonStyle {
    var on = false
    @State private var over = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: 13, weight: on ? .semibold : .regular)).padding(.horizontal, 10).frame(height: 28)
            .foregroundStyle(on ? Color.night : .ink)
            .background(on ? Color.ink : Color(0xffffff, over && enabled ? 0.17 : 0.08), in: RoundedRectangle(cornerRadius: 7))
            .opacity(enabled ? 1 : 0.75).contentShape(Rectangle()).onHover { over = $0 }
    }
}

/// Edits the steps of a move inside the HUD. Saved at once
struct StepsEditor: View {
    @ObservedObject var desk: Desk
    let store: MoveStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button { desk.close() } label: { Label(L("Back", "返回"), systemImage: "chevron.left") }
                Spacer()
                Button(L("Undo", "復原")) { desk.undo(store) }.disabled(desk.past.isEmpty).opacity(desk.past.isEmpty ? 0.35 : 1)
            }
            .buttonStyle(Quiet(pad: 8, tall: 28)).font(.system(size: 13)).padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 4)
            if let m = desk.move {
                Capped(most: 330) {
                    Reorder(items: m.steps, height: 42, begin: { desk.opened = nil }, done: { s in desk.edit(store) { $0.steps = s } }) { s, handle in row(s, handle) }
                }.padding(.horizontal, 14)
            }
            Button { desk.adding.toggle() } label: { Label(L("Add a step", "加一步"), systemImage: "plus") }
                .buttonStyle(KeyButton()).padding(.horizontal, 14).padding(.top, 10)
            if desk.adding {
                Wrap {
                    Button(L("Click", "點擊")) { add(.init(.click)) }
                    Button(L("Type", "輸入文字")) { add(.init(.type)) }
                    Button(L("Press Enter", "按 Enter")) { add(key(36)) }
                    Button(L("Press Tab", "按 Tab")) { add(key(48)) }
                    Button(L("Wait for text", "等待文字出現")) { add(.init(.wait)) }
                    Button(L("Ask me", "詢問我")) { add(.init(.ask, text: L("What should I type?", "要輸入甚麼？"))) }
                    Button(L("Wait for me", "停下等我")) { add(.init(.pause)) }
                }.buttonStyle(Pill()).padding(.horizontal, 14).padding(.top, 10)
            }
        }
    }

    private func key(_ code: UInt16) -> Move.Step { var s = Move.Step(.key); s.key = .init(code: code); return s }
    private func add(_ s: Move.Step) {
        var s = s
        s.app = desk.move?.steps.last?.app
        desk.edit(store) { $0.steps.append(s) }
        desk.adding = false
        desk.opened = nil
    }
    private func change(_ id: UUID, typed: String = "", _ f: (inout Move.Step) -> Void) {
        desk.edit(store, typed: typed) { m in if let i = m.steps.firstIndex(where: { $0.id == id }) { f(&m.steps[i]) } }
    }
    private func hint(_ s: Move.Step) -> String {
        switch s.kind {
        case .click: return s.icon == nil ? L("Text on the button", "按鈕上的文字") : L("By picture", "以圖辨認")
        case .type: return s.note.isEmpty ? L("What to type", "輸入甚麼") : s.note
        case .wait: return L("Text to wait for", "等待哪些文字")
        case .ask: return L("What to ask", "詢問甚麼")
        case .pause: return L("What you will do", "需要你做甚麼")
        case .key: return ""
        }
    }
    private static let names: [Move.Step.Kind: String] = [.click: L("Click", "點擊"), .type: L("Type", "輸入"), .key: L("Key", "按鍵"), .wait: L("Wait", "等待"), .ask: L("Ask", "詢問"), .pause: L("Pause", "停下")]

    private func row(_ s: Move.Step, _ handle: AnyView) -> some View {
        let open = desk.opened == s.id, asks = s.kind == .ask || s.kind == .pause
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                handle
                Text(Self.names[s.kind] ?? "").font(.system(size: 12, weight: .semibold)).foregroundStyle(asks ? Color(0x231800) : .ink)
                    .padding(.horizontal, 6).frame(minWidth: 34).padding(.vertical, 3)
                    .background(asks ? Color.gold : .key, in: RoundedRectangle(cornerRadius: 6))
                if s.kind == .key { Text(s.key?.name ?? "?").frame(maxWidth: .infinity, alignment: .leading) } else {
                    TextField(hint(s), text: Binding(get: { s.text }, set: { v in change(s.id, typed: "t\(s.id)") { if s.kind == .type { $0.retype(v) } else { $0.text = v } } }))
                        .modifier(Field(bad: s.lacks)).accessibilityLabel(hint(s))
                }
                if s.text.isEmpty, let m = desk.move, let img = store.image(s.icon, of: m.id) {
                    Image(img, scale: 2, label: Text(L("Picture of the button", "按鈕的樣子"))).resizable().scaledToFit().frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 5))
                }
                Button { desk.opened = open ? nil : s.id } label: {
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 30)
                }.buttonStyle(Quiet()).foregroundStyle(open ? Color.ink : .dim).accessibilityLabel(L("More", "更多"))
            }.frame(height: 42)
            if open { options(s).padding(.leading, 34).padding(.bottom, 11).padding(.top, 2) }
        }
    }

    private func options(_ s: Move.Step) -> some View {
        Wrap {
            if s.kind == .click {
                Button(L("Double-click", "按兩下")) { change(s.id) { $0.double.toggle() } }.buttonStyle(Pill(on: s.double))
                Button(L("Ask first", "點擊前詢問")) { change(s.id) { $0.confirm.toggle() } }.buttonStyle(Pill(on: s.confirm || s.mustConfirm)).disabled(s.mustConfirm)
                    .help(s.mustConfirm ? L("Paying, deleting and sending always ask first", "付款、刪除、送出等按鈕必定先詢問") : "")
            }
            if s.kind == .click || s.kind == .type {
                Button(L("Ask me instead", "改為詢問我")) {
                    change(s.id) {
                        $0.answer = s.kind == .click ? .click : .type
                        $0.text = s.kind == .type ? L("What should I type?", "要輸入甚麼？") : L("Which one should I click?", "要點擊哪一個？") + (s.text.isEmpty ? "" : L(" (last time “\(s.text)”)", "（上次「\(s.text)」）"))
                        $0.kind = .ask
                        $0.note = ""
                    }
                }
            }
            if s.kind == .type, let parts = s.parts, !parts.isEmpty { WordPicker(parts: parts) { i in change(s.id) { $0.parts?[i].varies.toggle() } } }
            if s.kind == .key {
                Button("Enter") { change(s.id) { $0.key = .init(code: 36) } }.buttonStyle(Pill(on: s.key == .init(code: 36)))
                Button("Tab") { change(s.id) { $0.key = .init(code: 48) } }.buttonStyle(Pill(on: s.key == .init(code: 48)))
            }
            if s.kind == .ask {
                Button(L("Type it", "輸入答案")) { change(s.id) { $0.answer = .type } }.buttonStyle(Pill(on: s.answer == .type))
                Button(L("Click those words", "點擊該文字")) { change(s.id) { $0.answer = .click } }.buttonStyle(Pill(on: s.answer == .click))
            }
            if s.kind == .click || s.kind == .wait {
                HStack(spacing: 2) {
                    Text(L("Wait up to", "最多等")).foregroundStyle(Color.dim).padding(.trailing, 4)
                    Button("−") { change(s.id, typed: "w\(s.id)") { $0.patience = max(5, $0.patience - 5) } }.accessibilityLabel(L("Five seconds less", "少五秒"))
                    Text(L("\(Int(s.patience)) s", "\(Int(s.patience)) 秒")).monospacedDigit().frame(minWidth: 44)
                    Button("+") { change(s.id, typed: "w\(s.id)") { $0.patience = min(300, $0.patience + 5) } }.accessibilityLabel(L("Five seconds more", "多五秒"))
                }.frame(height: 28)
            }
            Button(L("Delete", "刪除")) { desk.edit(store) { $0.steps.removeAll { $0.id == s.id } }; desk.opened = nil }.foregroundStyle(Color(0xff9d8a))
        }.buttonStyle(Pill()).font(.system(size: 13))
    }
}

extension ButtonStyle where Self == KeyButton {
    /// The yellow one: the next thing to do
    static func gold(down: Bool = false) -> KeyButton { KeyButton(fill: .gold, edge: Color(0xc98f0a), height: 42, text: Color(0x231800), down: down, heavy: true) }
}

/// A button that sinks 2 pt when pressed
struct KeyButton: ButtonStyle {
    var fill = Color.key, edge = Color(0x10141f), height = 38.0, text = Color.ink
    var down = false, heavy = false
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View {
        let sunk = c.isPressed || down
        return c.label.font(.system(size: heavy ? 15 : 14, weight: heavy ? .semibold : .medium)).foregroundStyle(text).frame(maxWidth: .infinity).frame(height: height)
            .background(fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .background { if !sunk { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(edge).offset(y: 2) } }
            .offset(y: sunk ? 2 : 0)
            .opacity(on ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}
