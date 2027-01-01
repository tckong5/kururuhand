import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
import Vision

/// A screenshot of the main display, and the conversion back to system coordinates (points, origin top left)
struct ScreenShot {
    let image: CGImage
    let bounds: CGRect   // The display in system coordinates

    var scale: CGFloat { CGFloat(image.width) / bounds.width }

    /// Image pixels (origin top left) → system coordinates
    func toGlobal(pixel p: CGPoint) -> CGPoint {
        CGPoint(x: bounds.minX + p.x / scale, y: bounds.minY + p.y / scale)
    }

    /// Vision's normalised rect (origin bottom left, 0–1) → system coordinates
    func toGlobal(normalizedRect r: CGRect) -> CGRect {
        CGRect(x: bounds.minX + r.minX * bounds.width,
               y: bounds.minY + (1 - r.maxY) * bounds.height,
               width: r.width * bounds.width,
               height: r.height * bounds.height)
    }
}

struct OCRLine {
    let text: String
    let candidate: VNRecognizedText
    let rect: CGRect     // System coordinates
}

enum ReaderError: LocalizedError {
    case noDisplay, cannotSave
    var errorDescription: String? {
        switch self {
        case .noDisplay: return L("Cannot find the main display (is Screen Recording allowed?)", "找不到主螢幕（是否已允許「螢幕錄製」權限？）")
        case .cannotSave: return L("Could not save the picture", "無法儲存圖片")
        }
    }
}

enum ScreenReader {

    // MARK: Screenshots (without our own HUD or the cursor)

    #if DEBUG
    /// A fake screen for tests. Not in release builds
    nonisolated(unsafe) static var fake: (@MainActor () -> ScreenShot)?
    #endif

    static func capture() async throws -> ScreenShot {
        #if DEBUG
        if let fake { return await fake() }
        #endif
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let mainID = CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == mainID }) ?? content.displays.first
        else { throw ReaderError.noDisplay }

        let myPID = ProcessInfo.processInfo.processIdentifier
        let me = content.applications.filter { $0.processID == myPID }
        let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])

        let bounds = CGDisplayBounds(display.displayID)
        let scale = CGFloat(filter.pointPixelScale)
        let cfg = SCStreamConfiguration()
        cfg.width = Int(bounds.width * scale)
        cfg.height = Int(bounds.height * scale)
        cfg.showsCursor = false

        let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        return ScreenShot(image: img, bounds: bounds)
    }

    // MARK: OCR (Vision, all on this Mac)

    static func ocr(_ shot: ScreenShot, languages: [String] = MoveFinder.languages) throws -> [OCRLine] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false
        req.recognitionLanguages = languages
        try VNImageRequestHandler(cgImage: shot.image, options: [:]).perform([req])
        return (req.results ?? []).compactMap { obs in
            guard let c = obs.topCandidates(1).first else { return nil }
            return OCRLine(text: c.string, candidate: c, rect: shot.toGlobal(normalizedRect: obs.boundingBox))
        }
    }

    /// macOS loads the model on first use, which can take a minute, so do it in the background at launch
    static func warmUp() {
        guard let ctx = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let img = ctx.makeImage() else { return }
        let shot = ScreenShot(image: img, bounds: CGRect(x: 0, y: 0, width: 64, height: 64))
        _ = try? ocr(shot)
    }

    /// The size of the button at p: fills outwards from its background to its edge. nil = it leaks out (a text button without a border). Only used for the aiming frame.
    static func buttonFrame(at p: CGPoint, in shot: ScreenShot) -> CGRect? {
        let s = shot.scale
        let area = CGRect(x: (p.x - shot.bounds.minX - 260) * s, y: (p.y - shot.bounds.minY - 60) * s, width: 520 * s, height: 120 * s).integral
            .intersection(CGRect(x: 0, y: 0, width: shot.image.width, height: shot.image.height))
        guard !area.isEmpty, let img = shot.image.cropping(to: area) else { return nil }
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = px.withUnsafeMutableBytes { b -> Bool in
            guard let g = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            g.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        let cx = Int((p.x - shot.bounds.minX) * s - area.minX), cy = Int((p.y - shot.bounds.minY) * s - area.minY)
        guard drawn, (0..<w).contains(cx), (0..<h).contains(cy) else { return nil }
        // The most common colour around the text is the background
        var votes: [Int: (n: Int, at: Int)] = [:]
        for y in max(0, cy - Int(10 * s))..<min(h, cy + Int(10 * s)) {
            for x in max(0, cx - Int(30 * s))..<min(w, cx + Int(30 * s)) {
                let i = y * w + x, k = Int(px[i * 4] >> 3) << 10 | Int(px[i * 4 + 1] >> 3) << 5 | Int(px[i * 4 + 2] >> 3)
                votes[k, default: (0, i)].n += 1
            }
        }
        guard let seed = votes.values.max(by: { ($0.n, $1.at) < ($1.n, $0.at) })?.at else { return nil }
        let base = (0..<3).map { Int(px[seed * 4 + $0]) }
        var seen = [Bool](repeating: false, count: w * h), stack = [seed]
        seen[seed] = true
        var x0 = w, x1 = 0, y0 = h, y1 = 0
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            if x == 0 || y == 0 || x == w - 1 || y == h - 1 { return nil }
            x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            for n in [i - 1, i + 1, i - w, i + w] where !seen[n] && (0..<3).allSatisfy({ abs(Int(px[n * 4 + $0]) - base[$0]) < 14 }) {
                seen[n] = true
                stack.append(n)
            }
        }
        let a = shot.toGlobal(pixel: CGPoint(x: area.minX + CGFloat(x0), y: area.minY + CGFloat(y0)))
        let b = shot.toGlobal(pixel: CGPoint(x: area.minX + CGFloat(x1 + 1), y: area.minY + CGFloat(y1 + 1)))
        let r = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        return r.width >= 30 && r.height >= 14 && r.contains(p) ? r : nil
    }

    private static func pixels(_ r: CGRect, _ shot: ScreenShot) -> [UInt8]? {
        let s = shot.scale
        let box = CGRect(x: (r.minX - shot.bounds.minX) * s, y: (r.minY - shot.bounds.minY) * s, width: r.width * s, height: r.height * s).integral
        guard CGRect(x: 0, y: 0, width: shot.image.width, height: shot.image.height).contains(box), let img = shot.image.cropping(to: box) else { return nil }
        var px = [UInt8](repeating: 0, count: img.width * img.height * 4)
        return px.withUnsafeMutableBytes { b in
            guard let g = CGContext(data: b.baseAddress, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            g.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
            return true
        } ? px : nil
    }

    /// Whether an area looks different in two pictures. nil = nothing to compare
    static func changed(_ r: CGRect, _ a: ScreenShot, _ b: ScreenShot, over: Double = 0.006, by: Int = 20) -> Bool? {
        guard a.image.width == b.image.width, let x = pixels(r, a), let y = pixels(r, b), x.count == y.count, !x.isEmpty else { return nil }
        var n = 0
        for i in stride(from: 0, to: x.count, by: 4) where (0..<3).contains(where: { abs(Int(x[i + $0]) - Int(y[i + $0])) > by }) { n += 1 }
        return Double(n) > Double(x.count / 4) * over
    }

    // MARK: Matching a picture

    static func gray(_ img: CGImage, width: Int, height: Int) -> [Float] {
        var bytes = [UInt8](repeating: 0, count: width * height)
        bytes.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return bytes.map { Float($0) }
    }

    /// Normalized cross-correlation: every place on a reduced screenshot that looks enough like the sample, best first
    static func findTemplates(_ tpl: CGImage, in shot: ScreenShot, threshold: Double) -> [(point: CGPoint, score: Double)] {
        let d = max(1, tpl.width / 20)               // Scale to a sample about 20 px wide, which is much faster
        let sw = shot.image.width / d, sh = shot.image.height / d
        let tw = tpl.width / d, th = tpl.height / d
        guard tw >= 4, th >= 4, sw > tw, sh > th else { return [] }

        let S = gray(shot.image, width: sw, height: sh)
        var T = gray(tpl, width: tw, height: th)
        let n = Double(tw * th)
        let tMean = T.reduce(0, +) / Float(n)
        for i in T.indices { T[i] -= tMean }
        let tNorm = Double(sqrt(T.reduce(0) { $0 + $1 * $1 }))
        guard tNorm > 1 else { return [] }          // The sample is one flat colour

        // Integral image: gives the sum and sum² of any window at once
        let iw = sw + 1
        var I1 = [Double](repeating: 0, count: iw * (sh + 1))
        var I2 = I1
        for y in 0..<sh {
            var r1 = 0.0, r2 = 0.0
            for x in 0..<sw {
                let v = Double(S[y * sw + x])
                r1 += v; r2 += v * v
                I1[(y + 1) * iw + x + 1] = I1[y * iw + x + 1] + r1
                I2[(y + 1) * iw + x + 1] = I2[y * iw + x + 1] + r2
            }
        }

        var found: [(score: Double, x: Int, y: Int)] = []
        S.withUnsafeBufferPointer { s in
            T.withUnsafeBufferPointer { t in
                I1.withUnsafeBufferPointer { a in
                    I2.withUnsafeBufferPointer { b in
                        for y in 0...(sh - th) {
                            for x in 0...(sw - tw) {
                                let i00 = y * iw + x, i01 = i00 + tw
                                let i10 = (y + th) * iw + x, i11 = i10 + tw
                                let sum = a[i11] - a[i01] - a[i10] + a[i00]
                                let sq = b[i11] - b[i01] - b[i10] + b[i00]
                                let varSum = sq - sum * sum / n
                                if varSum < n { continue }   // Flat area, skip it
                                var acc: Float = 0
                                for ty in 0..<th {
                                    let row = (y + ty) * sw + x, trow = ty * tw
                                    for tx in 0..<tw { acc += s[row + tx] * t[trow + tx] }
                                }
                                let score = Double(acc) / (varSum.squareRoot() * tNorm)
                                if score >= threshold { found.append((score, x, y)) }
                            }
                        }
                    }
                }
            }
        }
        // Neighbouring positions look alike too, so keep the best of each spot
        var kept: [(score: Double, x: Int, y: Int)] = []
        for f in found.sorted(by: { $0.score > $1.score }) where !kept.contains(where: { abs($0.x - f.x) < tw / 2 && abs($0.y - f.y) < th / 2 }) {
            kept.append(f)
            if kept.count == 12 { break }
        }
        return kept.map { f in
            (shot.toGlobal(pixel: CGPoint(x: (Double(f.x) + Double(tw) / 2) * Double(d), y: (Double(f.y) + Double(th) / 2) * Double(d))), f.score)
        }
    }

    static func savePNG(_ img: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw ReaderError.cannotSave }
        CGImageDestinationAddImage(dest, img, nil)
        guard CGImageDestinationFinalize(dest) else { throw ReaderError.cannotSave }
    }

    static func loadPNG(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    // MARK: Is the page still moving?

    static func signature(_ shot: ScreenShot) -> [Float] { gray(shot.image, width: 48, height: 32) }

    static func same(_ a: [Float], _ b: [Float]) -> Bool {
        guard a.count == b.count, !a.isEmpty else { return false }
        let diff = zip(a, b).reduce(Float(0)) { $0 + abs($1.0 - $1.1) }
        return diff / Float(a.count) < 1.5
    }
}
