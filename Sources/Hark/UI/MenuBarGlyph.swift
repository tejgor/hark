import AppKit

/// The app icon's mark (a dot with an arc around it, see design/AppIcon.svg),
/// drawn as a template image for the menu bar. Geometry is in the SVG's
/// 1024-unit space so the two stay in sync. `badged` adds a dot at the top
/// right, cut out from the mark, for an update waiting in the menu.
enum MenuBarGlyph {
    enum Variant: CaseIterable {
        case idle        // the mark as-is
        case listening   // an inner arc appears between dot and arc
        case processing  // arc dimmed
        case loading     // whole mark dimmed
    }

    static func image(_ variant: Variant, badged: Bool = false) -> NSImage {
        (badged ? badgedImages : images)[variant]!
    }

    private static let images = Dictionary(uniqueKeysWithValues: Variant.allCases.map { ($0, make($0, badged: false)) })
    private static let badgedImages = Dictionary(uniqueKeysWithValues: Variant.allCases.map { ($0, make($0, badged: true)) })

    // design/AppIcon.svg: dot at (418,512) r=66; arc r=246, stroke 76, ±62°.
    private static let center = CGPoint(x: 418, y: 512)
    private static let dotRadius: CGFloat = 66
    private static let arcRadius: CGFloat = 246
    private static let arcWidth: CGFloat = 76
    private static let arcSpan: CGFloat = 62
    // Bounding box of the mark, including the arc's round caps.
    private static let markBounds = CGRect(x: 352, y: 256.8, width: 350, height: 510.4)

    private static let imageSize = NSSize(width: 16, height: 18)
    private static let markHeight: CGFloat = 15.5
    private static let dimmed: CGFloat = 0.35
    // The badge, in image points (flipped: y down): a dot up and to the right
    // of the arc, in a wider image so the mark itself stays where it was, with
    // a transparent ring that keeps it apart from the arc.
    private static let badgedSize = NSSize(width: 19.5, height: 18)
    private static let badgeCenter = CGPoint(x: 16.3, y: 3.4)
    private static let badgeRadius: CGFloat = 2.5
    private static let badgeGap: CGFloat = 1

    private static func make(_ variant: Variant, badged: Bool) -> NSImage {
        let image = NSImage(size: badged ? badgedSize : imageSize, flipped: true) { rect in
            NSGraphicsContext.saveGraphicsState()
            let scale = markHeight / markBounds.height
            let transform = NSAffineTransform()
            transform.translateX(by: imageSize.width / 2, yBy: rect.midY)
            transform.scale(by: scale)
            transform.translateX(by: -markBounds.midX, yBy: -markBounds.midY)
            transform.concat()

            let dotAlpha: CGFloat = variant == .loading ? dimmed : 1
            let arcAlpha: CGFloat = (variant == .loading || variant == .processing) ? dimmed : 1

            NSColor.black.withAlphaComponent(dotAlpha).setFill()
            NSBezierPath(ovalIn: CGRect(x: center.x - dotRadius, y: center.y - dotRadius,
                                        width: dotRadius * 2, height: dotRadius * 2)).fill()

            NSColor.black.withAlphaComponent(arcAlpha).setStroke()
            arc(radius: arcRadius, width: arcWidth).stroke()

            if variant == .listening {
                NSColor.black.setStroke()
                arc(radius: 137, width: 58).stroke()
            }
            NSGraphicsContext.restoreGraphicsState()

            if badged {
                let ring = badgeRadius + badgeGap
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: CGRect(x: badgeCenter.x - ring, y: badgeCenter.y - ring,
                                            width: ring * 2, height: ring * 2)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSColor.black.setFill()
                NSBezierPath(ovalIn: CGRect(x: badgeCenter.x - badgeRadius, y: badgeCenter.y - badgeRadius,
                                            width: badgeRadius * 2, height: badgeRadius * 2)).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = badged ? "Hark: update available" : "Hark"
        return image
    }

    private static func arc(radius: CGFloat, width: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        path.appendArc(withCenter: center, radius: radius, startAngle: -arcSpan, endAngle: arcSpan)
        path.lineWidth = width
        path.lineCapStyle = .round
        return path
    }
}
