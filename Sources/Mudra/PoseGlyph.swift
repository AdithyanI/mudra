import AppKit

/// Mudra's own picture of each sign, drawn from which fingers are up, so a new sign gets its picture from
/// the same description as its rule and no sign depends on there being an emoji for it. One colour, as a
/// template image: it takes the colour of the text around it, in the menu, the Settings window and the pill.
enum PoseGlyph {
    private enum Thumb { case out, tucked }
    private enum Shape {
        /// A raised hand, palm to the camera: index to little finger, up or folded, and how far each leans.
        case hand(up: [Bool], lean: [CGFloat], thumb: Thumb)
        /// A fist on its side with the thumb standing up, or turned over.
        case fist(thumbUp: Bool)
    }

    private static func shape(_ pose: Pose) -> Shape {
        switch pose {
        case .openPalm: return .hand(up: [true, true, true, true], lean: [-13, -4, 5, 15], thumb: .out)
        case .peace: return .hand(up: [true, true, false, false], lean: [-13, 9, 0, 0], thumb: .tucked)
        case .horns: return .hand(up: [true, false, false, true], lean: [-7, 0, 0, 9], thumb: .tucked)
        case .littleFinger: return .hand(up: [false, false, false, true], lean: [0, 0, 0, 4], thumb: .tucked)
        case .indexFinger: return .hand(up: [true, false, false, false], lean: [-3, 0, 0, 0], thumb: .tucked)
        case .thumbsUp: return .fist(thumbUp: true)
        case .thumbsDown: return .fist(thumbUp: false)
        }
    }

    private static var cache: [String: NSImage] = [:]

    /// The sign as a square template image, so many points a side.
    static func image(_ pose: Pose, size: CGFloat) -> NSImage {
        let key = "\(pose.rawValue)-\(size)"
        if let image = cache[key] { return image }
        // Drawn once into a bitmap of its own, three pixels a point: the gaps are cut out of the shape, and
        // cutting must not reach whatever the image is later drawn over.
        let pixels = Int((size * 3).rounded(.up))
        let image = NSImage(size: NSSize(width: size, height: size))
        if let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            // The drawing below is in a box of 100, from the top left.
            context.translateBy(x: 0, y: CGFloat(pixels))
            context.scaleBy(x: CGFloat(pixels) / 100, y: -CGFloat(pixels) / 100)
            draw(shape(pose), in: context)
            if let bitmap = context.makeImage() {
                let rep = NSBitmapImageRep(cgImage: bitmap)
                rep.size = image.size
                image.addRepresentation(rep)
            }
        }
        image.isTemplate = true
        image.accessibilityDescription = pose.name
        cache[key] = image
        return image
    }

    private static func draw(_ shape: Shape, in context: CGContext) {
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.setStrokeColor(CGColor(gray: 0, alpha: 1))
        context.setLineCap(.round)
        func line(_ from: CGPoint, _ to: CGPoint, width: CGFloat, cut: Bool = false) {
            context.setBlendMode(cut ? .destinationOut : .normal)
            context.setLineWidth(width)
            context.move(to: from)
            context.addLine(to: to)
            context.strokePath()
            context.setBlendMode(.normal)
        }
        switch shape {
        case .hand(let up, let lean, let thumb):
            // Centred in the box: the thumb reaches left, the fingers up.
            context.translateBy(x: 3, y: -5)
            context.addPath(CGPath(roundedRect: CGRect(x: 29, y: 53, width: 46, height: 40), cornerWidth: 13, cornerHeight: 13, transform: nil))
            context.fillPath()
            let lengths: [CGFloat] = [35, 40, 36, 28]
            for finger in 0..<4 {
                let base = CGPoint(x: 34.6 + CGFloat(finger) * 11.6, y: 58)
                let length = up[finger] ? lengths[finger] : 9
                let angle = lean[finger] * .pi / 180
                line(base, CGPoint(x: base.x + sin(angle) * length, y: base.y - cos(angle) * length), width: 9.4)
            }
            switch thumb {
            case .out:
                line(CGPoint(x: 35, y: 80), CGPoint(x: 14, y: 60), width: 10.5)
            case .tucked:
                // Folded across the palm: its upper edge and tip, cut as a line so it reads at all in one colour.
                context.setBlendMode(.destinationOut)
                context.setLineWidth(3)
                context.setLineJoin(.round)
                context.move(to: CGPoint(x: 28, y: 72))
                context.addLine(to: CGPoint(x: 47, y: 67.5))
                context.addQuadCurve(to: CGPoint(x: 48, y: 80), control: CGPoint(x: 58, y: 72))
                context.strokePath()
                context.setBlendMode(.normal)
            }
        case .fist(let thumbUp):
            if !thumbUp {
                context.translateBy(x: 0, y: 100)
                context.scaleBy(x: 1, y: -1)
            }
            context.addPath(CGPath(roundedRect: CGRect(x: 24, y: 44, width: 54, height: 44), cornerWidth: 14, cornerHeight: 14, transform: nil))
            context.fillPath()
            line(CGPoint(x: 39, y: 54), CGPoint(x: 42, y: 19), width: 15)
            // The four fingers, folded one above the other.
            for y in [55.0, 66.0, 77.0] { line(CGPoint(x: 54, y: y), CGPoint(x: 80, y: y), width: 2.6, cut: true) }
        }
    }
}
