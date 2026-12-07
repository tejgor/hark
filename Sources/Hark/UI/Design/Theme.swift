import SwiftUI
import AppKit

/// Hark's design tokens ("Ember & Ink"). Every color is dynamic (light/dark);
/// never hard-code a color in a page, use these.
///
///     Text("Hello").foregroundStyle(Theme.ink2)
///     RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.surface)
///
/// AppKit code can use the `NSColor` twins in `Theme.NS`.
enum Theme {
    // MARK: Colors

    /// Accent: fills, dots, icons, selection borders. Never for body text on a light surface.
    static let ember = Color(nsColor: NS.ember)
    /// The only ember allowed for small text and links.
    static let emberText = Color(nsColor: NS.emberText)
    /// Ember at 10% (light) / 16% (dark): selected card fill, soft pills.
    static let emberSoft = Color(nsColor: NS.emberSoft)
    /// Primary button and brand dot fill (top to bottom).
    static let emberGradient = LinearGradient(colors: [Color(hex: 0xFF8048), Color(hex: 0xFF4A2B)],
                                              startPoint: .top, endPoint: .bottom)

    /// Primary text, strong strokes.
    static let ink = Color(nsColor: NS.ink)
    /// Secondary text (ink at 62%).
    static let ink2 = Color(nsColor: NS.ink2)
    /// Tertiary text, placeholders, inactive icons (ink at ~40%).
    static let ink3 = Color(nsColor: NS.ink3)

    /// Window background.
    static let paper = Color(nsColor: NS.paper)
    /// The inset sidebar panel.
    static let sidebar = Color(nsColor: NS.sidebar)
    /// Cards.
    static let surface = Color(nsColor: NS.surface)
    /// Text fields, sunken areas, segmented tracks; keycap faces in dark.
    static let well = Color(nsColor: NS.well)
    /// 1px borders and dividers.
    static let hairline = Color(nsColor: NS.hairline)
    /// A slightly stronger hairline for controls that need a visible edge (buttons, keycaps).
    static let hairlineStrong = Color(nsColor: NS.hairlineStrong)
    /// Hover backgrounds.
    static let hover = Color(nsColor: NS.hover)
    /// Pressed backgrounds (a step darker than `hover`).
    static let pressed = Color(nsColor: NS.pressed)

    /// Granted / ready (status dots and pills only).
    static let positive = Color(nsColor: NS.positive)
    /// Needs attention (status dots and pills only).
    static let warning = Color(nsColor: NS.warning)
    /// Errors and destructive actions. Always pair with an icon.
    static let danger = Color(nsColor: NS.danger)

    // HUD: appearance-independent, the HUD is always dark.
    static let hudInk = Color(hex: 0x121214)
    static let hudText = Color.white.opacity(0.92)
    static let hudDim = Color.white.opacity(0.55)
    static let hudHairline = Color.white.opacity(0.10)

    /// `NSColor` versions of the tokens for AppKit code (window backgrounds etc.).
    enum NS {
        static let ember = dynamic(light: hex(0xFF5A30), dark: hex(0xFF6A3D))
        static let emberText = dynamic(light: hex(0xD4431C), dark: hex(0xFF8A5E))
        static let emberSoft = dynamic(light: hex(0xFF5A30, 0.10), dark: hex(0xFF6A3D, 0.16))
        static let ink = dynamic(light: hex(0x17171A), dark: hex(0xF2F0EA))
        static let ink2 = dynamic(light: hex(0x17171A, 0.62), dark: hex(0xF2F0EA, 0.62))
        static let ink3 = dynamic(light: hex(0x17171A, 0.40), dark: hex(0xF2F0EA, 0.42))
        static let paper = dynamic(light: hex(0xF7F5F0), dark: hex(0x141416))
        static let sidebar = dynamic(light: hex(0xEEEBE4), dark: hex(0x0D0D0F))
        static let surface = dynamic(light: hex(0xFFFFFF), dark: hex(0x1C1C20))
        static let well = dynamic(light: hex(0xF0EDE7), dark: hex(0x0F0F11))
        static let hairline = dynamic(light: hex(0x17171A, 0.09), dark: hex(0xFFFFFF, 0.09))
        static let hairlineStrong = dynamic(light: hex(0x17171A, 0.14), dark: hex(0xFFFFFF, 0.13))
        static let hover = dynamic(light: hex(0x17171A, 0.05), dark: hex(0xFFFFFF, 0.06))
        static let pressed = dynamic(light: hex(0x17171A, 0.09), dark: hex(0xFFFFFF, 0.10))
        static let positive = dynamic(light: hex(0x2F9E6E), dark: hex(0x4CC38A))
        static let warning = dynamic(light: hex(0xC9841A), dark: hex(0xE5A63B))
        static let danger = dynamic(light: hex(0xC8323C), dark: hex(0xF0616A))

        static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
            NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            }
        }

        static func hex(_ rgb: UInt32, _ alpha: CGFloat = 1) -> NSColor {
            NSColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
                    green: CGFloat((rgb >> 8) & 0xFF) / 255,
                    blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
        }
    }

    // MARK: Type

    /// Raw fonts. Prefer `.textStyle(_:)`, which also applies the color, case,
    /// tracking and line spacing that go with each style. Interface text is
    /// Plus Jakarta Sans (`ui`), headings and transcripts are soft Fraunces
    /// (`serif`), timings are SF Mono. See `HarkFonts`.
    enum Font {
        static let pageTitle = serif(28, .medium)
        static let metric = serif(26, .medium).monospacedDigit()
        static let transcript = serif(14)
        static let transcriptLarge = serif(15.5)
        static let title = ui(13, .semibold)
        static let body = ui(13)
        static let caption = ui(11.5)
        static let eyebrow = ui(10.5, .semibold)
        static let mono = SwiftUI.Font.system(size: 11, weight: .regular, design: .monospaced)
        /// The "Hark" wordmark next to the mark.
        static let wordmark = serif(17, .medium)

        /// Interface text at any size, for the few places no style fits.
        /// SF Symbols keep `.system(size:weight:)`, which sizes them to match.
        static func ui(_ size: CGFloat, _ weight: SwiftUI.Font.Weight = .regular) -> SwiftUI.Font {
            HarkFonts.sans(size, weight)
        }

        /// Heading/transcript serif at any size.
        static func serif(_ size: CGFloat, _ weight: SwiftUI.Font.Weight = .regular) -> SwiftUI.Font {
            HarkFonts.serif(size, weight)
        }
    }

    /// Named text styles for `.textStyle(_:)`.
    enum TextStyle {
        case pageTitle, metric, transcript, transcriptLarge, title, body, caption, eyebrow, mono
    }

    // MARK: Layout

    /// 4-pt grid.
    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    /// Corner radii. Always use `style: .continuous`.
    enum Radius {
        static let card: CGFloat = 12
        static let control: CGFloat = 8
        static let chip: CGFloat = 6
        static let keycap: CGFloat = 5
        static let navRow: CGFloat = 7
        /// The inset sidebar panel. Concentric with the window corner: macOS 26
        /// windows have a much rounder corner than macOS 15 ones.
        static var sidebar: CGFloat {
            if #available(macOS 26, *) { return 18 }
            return 14
        }
    }

    // MARK: Motion

    enum Motion {
        /// Layout changes (things moving or resizing).
        static let layout = Animation.spring(response: 0.32, dampingFraction: 0.84)
        /// Hover and press fades.
        static let hover = Animation.easeOut(duration: 0.12)
        /// Page cross-fade in the main window.
        static let page = Animation.easeInOut(duration: 0.16)
        /// What `layout` becomes when Reduce Motion is on: a short fade, no movement.
        static let reduced = Animation.easeInOut(duration: 0.12)

        /// `layout`, or `reduced` when the user has Reduce Motion on.
        static func layout(reduceMotion: Bool) -> Animation { reduceMotion ? reduced : layout }
    }
}

extension Color {
    /// `Color(hex: 0xFF5A30)`. For tokens only; pages use `Theme`.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

// MARK: - Text styles

extension View {
    /// Applies one of Hark's text styles: font plus its default color, case,
    /// tracking and line spacing. The style's color wins over a later
    /// `.foregroundStyle`; for another color use `.font(Theme.Font.x)` instead.
    ///
    ///     Text("Recent").textStyle(.eyebrow)
    ///     Text(entry.text).textStyle(.transcript)
    ///     Text("412 ms").textStyle(.mono)
    func textStyle(_ style: Theme.TextStyle) -> some View {
        modifier(TextStyleModifier(style: style))
    }

    /// Animates `value` changes with `Theme.Motion.layout`, or a short fade when
    /// Reduce Motion is on.
    ///
    ///     .harkAnimation(value: isExpanded)
    func harkAnimation<V: Equatable>(value: V) -> some View {
        modifier(HarkAnimationModifier(value: value))
    }
}

private struct TextStyleModifier: ViewModifier {
    let style: Theme.TextStyle

    func body(content: Content) -> some View {
        switch style {
        case .pageTitle:
            content.font(Theme.Font.pageTitle).foregroundStyle(Theme.ink).tracking(-0.2)
        case .metric:
            content.font(Theme.Font.metric).foregroundStyle(Theme.ink).tracking(-0.3)
        case .transcript:
            content.font(Theme.Font.transcript).foregroundStyle(Theme.ink).lineSpacing(3)
        case .transcriptLarge:
            content.font(Theme.Font.transcriptLarge).foregroundStyle(Theme.ink).lineSpacing(4)
        case .title:
            content.font(Theme.Font.title).foregroundStyle(Theme.ink)
        case .body:
            content.font(Theme.Font.body).foregroundStyle(Theme.ink)
        case .caption:
            content.font(Theme.Font.caption).foregroundStyle(Theme.ink2)
        case .eyebrow:
            content.font(Theme.Font.eyebrow).foregroundStyle(Theme.ink3).textCase(.uppercase).tracking(0.7)
        case .mono:
            content.font(Theme.Font.mono).foregroundStyle(Theme.ink2)
        }
    }
}

private struct HarkAnimationModifier<V: Equatable>: ViewModifier {
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(Theme.Motion.layout(reduceMotion: reduceMotion), value: value)
    }
}

// MARK: - Snapshot mode

private struct SnapshotModeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True when the view is rendered by `Hark --snapshot`. Use it to make
    /// time-based content deterministic (seed a waveform, freeze a shimmer).
    var harkSnapshotMode: Bool {
        get { self[SnapshotModeKey.self] }
        set { self[SnapshotModeKey.self] = newValue }
    }
}
