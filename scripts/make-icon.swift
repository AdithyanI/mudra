// Draws Mudra's app icon (plate here, hand from icon-glyph.png) and writes AppIcon-1024.png into the folder given
// as the first argument. scripts/make-icon.sh turns that into AppIcon.icns.
import AppKit

let side = 1024
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                              samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                              bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)

// Apple's icon grid: an 824-point rounded square centred in the 1024 canvas.
let plate = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: plate, xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(srgbRed: 0.53, green: 0.69, blue: 0.57, alpha: 1),
           ending: NSColor(srgbRed: 0.27, green: 0.42, blue: 0.32, alpha: 1))!.draw(in: shape, angle: -90)

// The hand in Gyan mudra, thumb and index finger touching. Its shape is the
// white-on-clear picture beside this script: Apple's symbol set may not be used
// in an app icon.
let glyphFile = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("icon-glyph.png")
guard let glyph = NSImage(contentsOf: glyphFile), let pixels = glyph.representations.first else {
    fatalError("scripts/icon-glyph.png is missing")
}
let height: CGFloat = 590
let width = height * CGFloat(pixels.pixelsWide) / CGFloat(pixels.pixelsHigh)
// Nudged right and up: the ring on the left and the wrist make the bare centre look off.
let place = NSRect(x: 512 - width / 2 + 10, y: 512 - height / 2 + 6, width: width, height: height)

let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.2)
shadow.shadowBlurRadius = 26
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.set()
NSGraphicsContext.current?.imageInterpolation = .high
glyph.draw(in: place, from: .zero, operation: .sourceOver, fraction: 1)

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("AppIcon-1024.png"))
