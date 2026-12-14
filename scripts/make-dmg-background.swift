// Draws the picture behind the disk image's window: one arrow from where Mudra
// sits to where the Applications folder sits (scripts/dmg-settings.py), and one
// line of words under it. The rest is left clear and the arrow is a mid grey, so it reads
// on Finder's light and dark window alike. Writes dmg-background.png and its
// @2x twin beside this file: swift scripts/make-dmg-background.swift
import AppKit

let size = CGSize(width: 540, height: 330)
let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

for scale in [1, 2] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // Finder measures from the top; this context from the bottom. The icons' centres are 140 down.
    let y = size.height - 140 + 8
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 232, y: y))
    arrow.line(to: NSPoint(x: 306, y: y))
    arrow.move(to: NSPoint(x: 290, y: y + 16))
    arrow.line(to: NSPoint(x: 308, y: y))
    arrow.line(to: NSPoint(x: 290, y: y - 16))
    arrow.lineWidth = 6
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    NSColor(white: 0.55, alpha: 1).setStroke()
    arrow.stroke()
    // What the arrow cannot say: the app does not open by itself after the drag.
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let words = NSAttributedString(string: "Drag Mudra to Applications, then open it.", attributes: [
        .font: NSFont.systemFont(ofSize: 13, weight: .medium),
        .foregroundColor: NSColor(white: 0.55, alpha: 1),
        .paragraphStyle: style,
    ])
    words.draw(in: NSRect(x: 0, y: size.height - 268, width: size.width, height: 20))
    NSGraphicsContext.current = nil
    let name = scale == 1 ? "dmg-background.png" : "dmg-background@2x.png"
    try! rep.representation(using: .png, properties: [:])!.write(to: here.appendingPathComponent(name))
}
