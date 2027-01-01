import CoreGraphics
import Foundation

/// Finds taught buttons on screen: by text first, then by picture. If several look the same it counts as not found. Better to stop than to press the wrong one.
enum MoveFinder {
    static let languages = ["zh-Hant", "en-US"]

    struct Word { let text: String; let rect: CGRect }
    enum Hit { case at(CGPoint, nearby: String), many(Int), none }

    /// Splits a line into chunks ("Cancel      OK" is two)
    static func words(in line: OCRLine, shot: ScreenShot) -> [Word] {
        var parts: [(r: Range<String.Index>, rect: CGRect)] = []
        var i = line.text.startIndex
        while i < line.text.endIndex {
            guard !line.text[i].isWhitespace else { i = line.text.index(after: i); continue }
            let end = line.text[i...].firstIndex(where: \.isWhitespace) ?? line.text.endIndex
            let box = (try? line.candidate.boundingBox(for: i..<end)?.boundingBox).map { shot.toGlobal(normalizedRect: $0) } ?? line.rect
            if let last = parts.last, box.minX - last.rect.maxX < line.rect.height * 0.9 {
                parts[parts.count - 1] = (last.r.lowerBound..<end, last.rect.union(box))
            } else { parts.append((i..<end, box)) }
            i = end
        }
        return parts.map { Word(text: String(line.text[$0.r]), rect: $0.rect) }
    }

    static func normal(_ s: String) -> String {
        String((s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s).lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static func close(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let x = Array(a), y = Array(b)
        guard min(x.count, y.count) >= 5, abs(x.count - y.count) <= 1 else { return false }      // OCR may get one letter wrong
        let head = zip(x, y).prefix { $0 == $1 }.count
        let tail = zip(x.reversed(), y.reversed()).prefix { $0 == $1 }.count
        // Digits must match: “Day 11” is not “Day 12”
        return head + tail >= max(x.count, y.count) - 1 && a.filter(\.isNumber) == b.filter(\.isNumber)
    }

    /// While teaching: which words were clicked. On the empty part of a button, take the nearest chunk on that line.
    static func word(at p: CGPoint, in all: [Word]) -> Word? {
        func gap(_ r: CGRect) -> CGFloat { max(0, r.minX - p.x, p.x - r.maxX) }
        return all.filter { abs($0.rect.midY - p.y) < max(12, $0.rect.height * 0.9) && gap($0.rect) < 50 && !normal($0.text).isEmpty && $0.text.count <= 40 }
            .min { gap($0.rect) < gap($1.rect) }
    }

    static func find(_ step: Move.Step, icon: CGImage?, context: CGImage?, words: [Word], shot: ScreenShot) -> Hit {
        let want = normal(step.text)
        var spots: [CGPoint] = []
        if !want.isEmpty {
            func point(_ w: Word) -> CGPoint { CGPoint(x: w.rect.midX + step.offset.x, y: w.rect.midY + step.offset.y) }
            spots = words.filter { close(normal($0.text), want) }.map(point)
            if spots.isEmpty {                               // Only extra digits are allowed, as in “Inbox 1”. “Not OK” is not “OK”
                spots = words.filter { normal($0.text).contains(want) && !want.contains(where: \.isNumber)
                    && normal($0.text).replacingOccurrences(of: want, with: "").allSatisfy(\.isNumber) }.map(point)
            }
        }
        if spots.isEmpty, let icon {
            spots = ScreenReader.findTemplates(icon, in: shot, threshold: want.isEmpty ? 0.88 : 0.94).map(\.point)
            // Looks similar, but clearly has other words on it, so it is not the one
            if !want.isEmpty { spots.removeAll { p in words.contains { $0.rect.insetBy(dx: -4, dy: -4).contains(p) && normal($0.text).count >= 2 } } }
        }
        spots.removeAll { !shot.bounds.contains($0) }
        guard let first = spots.first else { return .none }
        var pick = first
        if spots.count > 1 {
            // Several the same: compare what is beside them, or else use the taught position
            let ranked = spots.map { ($0, likeness(context, around: step.around, at: $0, in: shot)) }.sorted { $0.1 > $1.1 }
            if ranked[0].1 > 0.5, ranked[0].1 - ranked[1].1 > 0.05 { pick = ranked[0].0 }
            else if let same = spots.first(where: { hypot($0.x - step.spot.x, $0.y - step.spot.y) < 15 }) { pick = same }
            else { return .many(spots.count) }
        }
        let near = words.filter { $0.rect.insetBy(dx: -30, dy: -26).contains(pick) }.map(\.text).joined(separator: " ")
        return .at(pick, nearby: near)
    }

    static func shows(_ text: String, words: [Word]) -> Bool {
        let want = normal(text)
        return !want.isEmpty && words.contains { normal($0.text).contains(want) || close(normal($0.text), want) }
    }

    // MARK: Pictures

    static func crop(_ r: CGRect, at p: CGPoint, in shot: ScreenShot) -> CGImage? {
        let g = r.offsetBy(dx: p.x, dy: p.y)
        guard shot.bounds.insetBy(dx: -1, dy: -1).contains(g) else { return nil }
        let s = shot.scale
        return shot.image.cropping(to: CGRect(x: (g.minX - shot.bounds.minX) * s, y: (g.minY - shot.bounds.minY) * s,
                                              width: g.width * s, height: g.height * s).integral)
    }
    static func likeness(_ a: CGImage?, at p: CGPoint, half: CGSize, in shot: ScreenShot) -> Double {
        likeness(a, around: CGRect(x: -half.width, y: -half.height, width: half.width * 2, height: half.height * 2), at: p, in: shot)
    }
    static func likeness(_ a: CGImage?, around r: CGRect, at p: CGPoint, in shot: ScreenShot) -> Double {
        guard let a, let b = crop(r, at: p, in: shot) else { return 0 }
        return likeness(a, b)
    }
    /// −1 to 1, 1 = identical
    static func likeness(_ a: CGImage, _ b: CGImage) -> Double {
        let w = min(150, max(8, a.width / 4)), h = min(60, max(8, a.height / 4))
        let x = ScreenReader.gray(a, width: w, height: h).map(Double.init), y = ScreenReader.gray(b, width: w, height: h).map(Double.init)
        let mx = x.reduce(0, +) / Double(x.count), my = y.reduce(0, +) / Double(y.count)
        var xy = 0.0, xx = 0.0, yy = 0.0
        for i in x.indices { xy += (x[i] - mx) * (y[i] - my); xx += (x[i] - mx) * (x[i] - mx); yy += (y[i] - my) * (y[i] - my) }
        return xx > 1 && yy > 1 ? xy / (xx * yy).squareRoot() : 0
    }

    // MARK: Teaching

    /// Builds a step from the screenshot taken before the click. icon / context are for finding it again.
    static func learn(click p: CGPoint, words all: [Word], shot: ScreenShot, clean: ScreenShot) -> (step: Move.Step, icon: CGImage?, context: CGImage?) {
        var s = Move.Step(.click)
        s.spot = p
        if let w = word(at: p, in: all) {
            s.text = w.text.trimmingCharacters(in: .whitespacesAndNewlines)
            s.offset = CGPoint(x: p.x - w.rect.midX, y: p.y - w.rect.midY)
        }
        let b = shot.bounds
        let x0 = max(-300, b.minX - p.x), x1 = min(300, b.maxX - p.x), y0 = max(-24, b.minY - p.y), y1 = min(24, b.maxY - p.y)
        s.around = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        s.confirm = Danger.matches(s.text)
        // The cursor may have changed the button's colour. Use the picture from before the hover if there is one.
        let box = CGRect(x: -22, y: -22, width: 44, height: 44)
        let now = crop(box, at: p, in: shot), before = crop(box, at: p, in: clean)
        let icon = now.flatMap { n in before.map { likeness(n, $0) > 0.6 ? $0 : n } } ?? now
        return (s, icon, crop(s.around, at: p, in: shot))
    }
}
