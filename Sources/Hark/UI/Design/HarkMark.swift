import SwiftUI

/// The brand mark: an ember dot with an ink arc, drawn from the geometry in
/// design/AppIcon.svg (the same numbers as `MenuBarGlyph`).
///
///     HarkMark(size: 20)                                     // idle
///     HarkMark(size: 18, state: controller.phase.markState)  // reflects dictation state
///
/// States: `.idle`; `.listening` adds the inner arc (gently breathing);
/// `.processing` orbits the arc around the dot; `.loading` dims the mark.
/// `size` is the mark's height; the frame is `size` x `size` with the mark
/// centered. While processing the orbiting arc may draw slightly outside it.
/// Animations stop with Reduce Motion (processing then shows a dimmed arc).
struct HarkMark: View {
    enum State: Hashable { case idle, listening, processing, loading }

    var size: CGFloat = 20
    var state: State = .idle
    /// Arc color. Defaults to ink (so it flips in dark mode / the dark HUD).
    var arcColor: Color = Theme.ink

    init(size: CGFloat = 20, state: State = .idle, arcColor: Color = Theme.ink) {
        self.size = size
        self.state = state
        self.arcColor = arcColor
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.harkSnapshotMode) private var snapshot

    // design/AppIcon.svg: dot at (418,512) r=66; arc r=246, stroke 76, ±62°;
    // inner (listening) arc r=137, stroke 58. Mark bounds incl. round caps:
    private static let bounds = CGRect(x: 352, y: 256.8, width: 350, height: 510.4)
    private static let center = CGPoint(x: 418, y: 512)

    private var scale: CGFloat { size / Self.bounds.height }
    private var markWidth: CGFloat { Self.bounds.width * scale }
    /// Dot center in the mark's own frame.
    private var dot: CGPoint {
        CGPoint(x: (Self.center.x - Self.bounds.minX) * scale, y: (Self.center.y - Self.bounds.minY) * scale)
    }

    private var animates: Bool {
        !reduceMotion && !snapshot && (state == .processing || state == .listening)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !animates)) { context in
            // Still frames (snapshot, Reduce Motion) use a fixed moment: the
            // processing arc a little past its resting angle.
            let t = animates ? context.date.timeIntervalSinceReferenceDate : 1.1 * (330.0 / 360.0)
            mark(time: t)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func mark(time t: Double) -> some View {
        let dotR = 66 * scale
        let still = reduceMotion && state == .processing
        let arcOpacity: Double = state == .loading || still ? 0.35 : 1
        let orbit: Double = state == .processing && !still ? (t.truncatingRemainder(dividingBy: 1.1) / 1.1) * 360 : 0
        let breathe = state == .listening ? (animates ? 0.55 + 0.45 * (0.5 + 0.5 * sin(t * 4.2)) : 1) : 0
        let anchor = UnitPoint(x: dot.x / markWidth, y: dot.y / size)

        return ZStack(alignment: .topLeading) {
            Circle()
                .fill(Theme.emberGradient)
                .frame(width: dotR * 2, height: dotR * 2)
                .position(dot)
                .opacity(state == .loading ? 0.55 : 1)
            ArcShape(center: dot, radius: 246 * scale)
                .stroke(arcColor, style: StrokeStyle(lineWidth: 76 * scale, lineCap: .round))
                .opacity(arcOpacity)
                .rotationEffect(.degrees(orbit), anchor: anchor)
            if state == .listening {
                ArcShape(center: dot, radius: 137 * scale)
                    .stroke(arcColor, style: StrokeStyle(lineWidth: 58 * scale, lineCap: .round))
                    .opacity(breathe)
            }
        }
        .frame(width: markWidth, height: size)
    }
}

/// A ±62° arc around `center`, opening to the right.
private struct ArcShape: Shape {
    let center: CGPoint
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addRelativeArc(center: center, radius: radius, startAngle: .degrees(-62), delta: .degrees(124))
        return p
    }
}

/// The mark plus the "Hark" wordmark in the serif face.
///
///     HarkWordmark()                     // 20pt mark, 17pt word
///     HarkWordmark(state: phase.markState)
struct HarkWordmark: View {
    var state: HarkMark.State = .idle
    var markSize: CGFloat = 20

    var body: some View {
        HStack(spacing: 7) {
            HarkMark(size: markSize, state: state)
            Text("Hark")
                .font(Theme.Font.wordmark)
                .foregroundStyle(Theme.ink)
                .tracking(-0.2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hark")
    }
}
