#!/usr/bin/env swift
import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let fm = FileManager.default
let iconsetDir = fm.temporaryDirectory.appendingPathComponent("SignPulse-\(UUID().uuidString).iconset", isDirectory: true)
try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: iconsetDir) }

func renderIcon(pixelSize: Int) -> NSImage {
    let size = NSSize(width: pixelSize, height: pixelSize)
    let image = NSImage(size: size)
    image.lockFocus()
    defer { image.unlockFocus() }

    let rect = NSRect(origin: .zero, size: size)
    let pad = CGFloat(pixelSize) * 0.08
    let cardRect = rect.insetBy(dx: pad, dy: pad)
    let radius = cardRect.width * 0.225

    // Deep slate-emerald gradient squircle
    let bgPath = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)
    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.07, green: 0.14, blue: 0.22, alpha: 1.0),
        NSColor(calibratedRed: 0.05, green: 0.28, blue: 0.30, alpha: 1.0),
        NSColor(calibratedRed: 0.09, green: 0.45, blue: 0.39, alpha: 1.0),
    ])!
    gradient.draw(in: bgPath, angle: -55)

    // Subtle inner rim highlight
    NSColor.white.withAlphaComponent(0.16).setStroke()
    bgPath.lineWidth = max(1, CGFloat(pixelSize) * 0.015)
    bgPath.stroke()

    // Crisp SF Symbol shield/seal in center
    let symbolConfig = NSImage.SymbolConfiguration(pointSize: CGFloat(pixelSize) * 0.44, weight: .semibold)
    if let sym = NSImage(systemSymbolName: "checkmark.seal.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(symbolConfig)
    {
        let tinted = NSImage(size: sym.size)
        tinted.lockFocus()
        NSColor.white.withAlphaComponent(0.95).set()
        let symRect = NSRect(origin: .zero, size: sym.size)
        sym.draw(in: symRect)
        symRect.fill(using: .sourceAtop)
        tinted.unlockFocus()

        let drawOrigin = NSPoint(
            x: (size.width - sym.size.width) / 2.0,
            y: (size.height - sym.size.height) / 2.0
        )
        tinted.draw(at: drawOrigin, from: .zero, operation: .sourceOver, fraction: 1.0)
    }

    return image
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (filename, px) in specs {
    let img = renderIcon(pixelSize: px)
    guard let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:])
    else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try png.write(to: iconsetDir.appendingPathComponent(filename))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outputPath]
try proc.run()
proc.waitUntilExit()
if proc.terminationStatus != 0 {
    fputs("iconutil failed with exit code \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}
