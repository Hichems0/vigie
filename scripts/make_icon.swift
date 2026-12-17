// Draws the app icon (a camera lens) and writes Resources/AppIcon.icns.
// Run from the repo root: swiftc scripts/make_icon.swift -o /tmp/make_icon && /tmp/make_icon
import AppKit

func draw(size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = size / 1024

    // Rounded square background, dark slate gradient (macOS icon grid: 824 pt inside 1024).
    let bg = NSBezierPath(roundedRect: NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s),
                          xRadius: 185 * s, yRadius: 185 * s)
    NSGradient(starting: NSColor(calibratedRed: 0.20, green: 0.24, blue: 0.30, alpha: 1),
               ending: NSColor(calibratedRed: 0.07, green: 0.09, blue: 0.12, alpha: 1))!.draw(in: bg, angle: -90)

    let center = NSPoint(x: 512 * s, y: 500 * s)
    func circle(_ r: CGFloat, _ color: NSColor) {
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - r * s, y: center.y - r * s, width: 2 * r * s, height: 2 * r * s)).fill()
    }
    circle(270, NSColor(calibratedWhite: 0.86, alpha: 1))       // lens ring
    circle(228, NSColor(calibratedWhite: 0.16, alpha: 1))       // barrel
    circle(170, NSColor(calibratedRed: 0.10, green: 0.22, blue: 0.36, alpha: 1)) // glass
    circle(92, NSColor(calibratedRed: 0.04, green: 0.07, blue: 0.11, alpha: 1))  // pupil
    // Reflection
    NSColor(calibratedWhite: 1, alpha: 0.85).setFill()
    NSBezierPath(ovalIn: NSRect(x: center.x - 95 * s, y: center.y + 50 * s, width: 62 * s, height: 62 * s)).fill()
    // Recording light
    NSColor(calibratedRed: 0.95, green: 0.27, blue: 0.23, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: 742 * s, y: 742 * s, width: 72 * s, height: 72 * s)).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        let data = draw(size: CGFloat(base * scale)).representation(using: .png, properties: [:])!
        try data.write(to: iconset.appendingPathComponent(name))
    }
}
let out = URL(fileURLWithPath: "Resources/AppIcon.icns")
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try task.run()
task.waitUntilExit()
print(task.terminationStatus == 0 ? "Wrote \(out.path)" : "iconutil failed")
