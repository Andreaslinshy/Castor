import AppKit
import Foundation

guard CommandLine.arguments.count >= 3 else {
    fputs("Usage: generate_iconset.swift <source-image> <output-iconset-dir>\n", stderr)
    exit(1)
}

let sourcePath = CommandLine.arguments[1]
let iconsetPath = CommandLine.arguments[2]

guard let srcImage = NSImage(contentsOfFile: sourcePath) else {
    fputs("Error: could not load image at \(sourcePath)\n", stderr)
    exit(1)
}

let fileManager = FileManager.default
try fileManager.createDirectory(atPath: iconsetPath, withIntermediateDirectories: true)

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in sizes {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fputs("Error: failed to allocate bitmap for \(px)x\(px)\n", stderr)
        exit(1)
    }

    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current = context
    context?.imageInterpolation = .high

    let fullSize = CGFloat(px)
    let inset = fullSize * 0.08
    let innerRect = NSRect(x: inset, y: inset, width: fullSize - 2 * inset, height: fullSize - 2 * inset)
    let cornerRadius = innerRect.width * 0.225

    let clipPath = NSBezierPath(roundedRect: innerRect, xRadius: cornerRadius, yRadius: cornerRadius)
    clipPath.addClip()
    srcImage.draw(in: innerRect, from: .zero, operation: .sourceOver, fraction: 1.0)

    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fputs("Error: failed to encode PNG for \(filename)\n", stderr)
        exit(1)
    }
    let outURL = URL(fileURLWithPath: iconsetPath).appendingPathComponent(filename)
    try pngData.write(to: outURL)
}
