// source.png → AppIcon.icns (the standard macOS rounded shape: a 1024 canvas with an 824 picture)
// Usage, from the project folder: swift Icon/make-icon.swift Icon/source.png Icon/AppIcon.icns
import AppKit
import SwiftUI

let args = CommandLine.arguments
guard args.count == 3, let image = NSImage(contentsOfFile: args[1]),
      let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("Usage: make-icon.swift <picture> <AppIcon.icns>"); exit(1)
}
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = points * scale
        let context = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .high
        let k = CGFloat(px) / 1024
        let rect = CGRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k)
        context.addPath(RoundedRectangle(cornerRadius: 185.4 * k, style: .continuous).path(in: rect).cgPath)
        context.clip()
        context.draw(source, in: rect)
        let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: iconset.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", iconset.path, "-o", args[2]]
try tool.run(); tool.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
exit(tool.terminationStatus)
