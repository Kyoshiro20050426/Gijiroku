// Turns the square artwork in art/ into app icons: a rounded tile on a transparent
// canvas, as macOS icons are drawn (an 824-point tile on a 1024-point canvas).
//   swift scripts/make-icons.swift
// Writes Resources/AppIcon.icns (the normal, green icon) and
// Resources/AppIcon-Recording.png (the red icon shown in the Dock while recording).
import AppKit

func tile(_ source: NSImage, size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    let s = CGFloat(size)
    let inset = s * 100 / 1024
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let path = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -s * 10 / 1024)
    shadow.shadowBlurRadius = s * 20 / 1024
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.black.setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()
    path.addClip()
    // The artwork has a wide black margin; use its middle 76% so the mark fills the tile.
    let w = source.size.width, h = source.size.height
    let crop = NSRect(x: w * 0.12, y: h * 0.12, width: w * 0.76, height: h * 0.76)
    source.draw(in: rect, from: crop, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
func load(_ path: String) -> NSImage {
    guard let image = NSImage(contentsOfFile: path) else { fatalError("cannot read \(path)") }
    return image
}

let normal = load("art/icon.jpg")
let iconset = NSTemporaryDirectory() + "AppIcon.iconset"
try? fm.removeItem(atPath: iconset)
try! fm.createDirectory(atPath: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! tile(normal, size: base).write(to: URL(fileURLWithPath: "\(iconset)/icon_\(base)x\(base).png"))
    try! tile(normal, size: base * 2).write(to: URL(fileURLWithPath: "\(iconset)/icon_\(base)x\(base)@2x.png"))
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset, "-o", "Resources/AppIcon.icns"]
try! task.run()
task.waitUntilExit()
precondition(task.terminationStatus == 0, "iconutil failed")

try! tile(load("art/icon-recording.jpg"), size: 1024).write(to: URL(fileURLWithPath: "Resources/AppIcon-Recording.png"))
print("Wrote Resources/AppIcon.icns and Resources/AppIcon-Recording.png")
