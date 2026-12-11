// Renders the TokenStat app icon and packs it into Resources/AppIcon.icns.
// Usage: swift scripts/make-icon.swift
//
// Design mirrors the menu bar icon: a three-light stoplight (green lit) above
// a usage bar, on a dark macOS-style rounded square.
import AppKit

let S: CGFloat = 1024

func render() -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    defer { NSGraphicsContext.restoreGraphicsState() }

    // ── Background: rounded square on the macOS icon grid (824 pt in 1024) ──
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 24
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.set()
    NSColor(calibratedWhite: 0.11, alpha: 1).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(starting: NSColor(calibratedRed: 0.20, green: 0.21, blue: 0.23, alpha: 1),
               ending:   NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.11, alpha: 1))!
        .draw(in: shape, angle: -90)
    NSColor.white.withAlphaComponent(0.07).setStroke()
    let rim = NSBezierPath(roundedRect: tile.insetBy(dx: 1.5, dy: 1.5), xRadius: 184, yRadius: 184)
    rim.lineWidth = 3
    rim.stroke()

    // ── Stoplight: red / yellow dim, green lit ──
    let d: CGFloat = 128, gap: CGFloat = 56
    let groupW = 3 * d + 2 * gap
    let x0 = (S - groupW) / 2
    let lightsY: CGFloat = 520
    let lights: [(NSColor, Bool)] = [
        (NSColor(calibratedRed: 1.00, green: 0.27, blue: 0.23, alpha: 1), false),
        (NSColor(calibratedRed: 1.00, green: 0.80, blue: 0.00, alpha: 1), false),
        (NSColor(calibratedRed: 0.20, green: 0.84, blue: 0.29, alpha: 1), true),
    ]
    for (i, (c, on)) in lights.enumerated() {
        let r = NSRect(x: x0 + CGFloat(i) * (d + gap), y: lightsY, width: d, height: d)
        if on {
            NSGraphicsContext.saveGraphicsState()
            let glow = NSShadow()
            glow.shadowColor = c.withAlphaComponent(0.75)
            glow.shadowBlurRadius = 60
            glow.shadowOffset = .zero
            glow.set()
            c.setFill()
            NSBezierPath(ovalIn: r).fill()
            NSGraphicsContext.restoreGraphicsState()
        } else {
            c.withAlphaComponent(0.22).setFill()
            NSBezierPath(ovalIn: r).fill()
        }
    }

    // ── Usage bar ──
    let barH: CGFloat = 64
    let bar = NSRect(x: x0, y: 380, width: groupW, height: barH)
    NSColor.white.withAlphaComponent(0.12).setFill()
    NSBezierPath(roundedRect: bar, xRadius: barH / 2, yRadius: barH / 2).fill()
    let fill = NSRect(x: bar.minX, y: bar.minY, width: bar.width * 0.62, height: barH)
    NSColor(calibratedWhite: 0.92, alpha: 1).setFill()
    NSBezierPath(roundedRect: fill, xRadius: barH / 2, yRadius: barH / 2).fill()

    return rep
}

// ── Write PNGs at every iconset size, then pack with iconutil ──
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

let master = render()
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let ctx = NSGraphicsContext(bitmapImageRep: out)!
        ctx.imageInterpolation = .high
        NSGraphicsContext.current = ctx
        master.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! out.representation(using: .png, properties: [:])!
            .write(to: iconset.appendingPathComponent(name))
    }
}

let resources = root.appendingPathComponent("Resources")
try! FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
try! master.representation(using: .png, properties: [:])!
    .write(to: resources.appendingPathComponent("AppIcon.png"))

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path]
try! p.run()
p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
