import Foundation

/// State for looking after what was taught: the menu, the list and the steps.
@MainActor
final class Desk: ObservableObject {
    enum Menu { case main, hand, keys }
    /// The thing just deleted, which can still come back
    struct Gone { let move: Move, url: URL }

    @Published var menu: Menu?
    @Published private(set) var editing = false
    @Published private(set) var gone: Gone?
    @Published private(set) var move: Move?          // The one whose steps are being edited
    @Published private(set) var past: [Move] = []
    @Published var opened: UUID?                     // The step whose “More” is open
    @Published var adding = false
    @Published var note: String?                     // The line under the title
    private var typing = ""                          // Continuous typing counts as one undo

    /// Esc: step back one level. false = nothing was open
    func back() -> Bool {
        if menu != nil { menu = menu == .main ? nil : .main; return true }
        if move != nil { close(); return true }
        if editing { endEdit(); return true }
        return false
    }

    // MARK: The list

    func startEdit() { menu = nil; editing = true; note = nil }
    func endEdit() { editing = false; gone = nil; note = nil }

    func rename(_ m: Move, to raw: String, _ store: MoveStore) {
        let name = String(raw.trimmingCharacters(in: .whitespaces).prefix(30))
        guard !name.isEmpty, name != m.name, var new = store.moves.first(where: { $0.id == m.id }) else { return }
        new.name = name
        save(new, store)
    }
    func renumber(_ m: Move, to raw: String, _ store: MoveStore) {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard s != m.number.map(String.init) ?? "", var new = store.moves.first(where: { $0.id == m.id }) else { return }
        if let why = store.trouble(number: s, for: m.id) { note = why; return }
        new.number = Int(s)
        save(new, store)
    }
    private func save(_ m: Move, _ store: MoveStore) {
        do { try store.save(m); note = L("Saved", "已儲存") } catch { note = L("Could not save: \(error.localizedDescription)", "無法儲存：\(error.localizedDescription)") }
    }
    func delete(_ m: Move, _ store: MoveStore) {
        do {
            note = nil
            guard let url = try store.trash(m.id) else { note = L("Deleted. It is in the Trash", "已刪除，可在垃圾桶找到"); return }
            gone = Gone(move: m, url: url)
        } catch { note = L("Could not delete: \(error.localizedDescription)", "無法刪除：\(error.localizedDescription)") }
    }
    func undelete(_ store: MoveStore) {
        guard var g = gone?.move, let url = gone?.url else { return }
        gone = nil
        do {
            try store.restore(g, from: url)
            note = L("Restored", "已復原")
            // Its number may have been given to another one meanwhile
            if let n = g.number, store.moves.contains(where: { $0.number == n && $0.id != g.id }) {
                g.number = store.free
                try store.save(g)
                note = L("Restored as number \(g.number!)", "已復原，改為 \(g.number!) 號")
            }
        } catch { note = L("Could not restore: \(error.localizedDescription). Check the Trash", "無法復原：\(error.localizedDescription)。請查看垃圾桶") }
    }

    // MARK: Steps

    func open(_ m: Move) { endEdit(); move = m; past = []; opened = nil; adding = false; typing = "" }
    func close() { move = nil; startEdit() }

    /// typed: the box being typed in. Continuous typing in one box is recorded once
    func edit(_ store: MoveStore, typed: String = "", _ change: (inout Move) -> Void) {
        guard var m = move else { return }
        change(&m)
        guard m != move else { return }
        if typed.isEmpty || typed != typing { past.append(move!) }
        typing = typed
        keep(m, store)
    }
    func undo(_ store: MoveStore) {
        guard let m = past.popLast() else { return }
        typing = ""
        opened = nil
        keep(m, store)
    }
    private func keep(_ m: Move, _ store: MoveStore) {
        move = m
        note = nil
        do { try store.save(m) } catch { note = L("Could not save: \(error.localizedDescription)", "無法儲存：\(error.localizedDescription)") }
    }
}
