import SwiftUI
import AppKit
import UniformTypeIdentifiers
import HarkCore

// Non-interactive indicators: keycaps, status pills, speed meters, stat tiles, app icons.

// MARK: - Keycap

/// A drawn key with a subtle bottom edge. Text keys or SF Symbols, three sizes.
/// Aligns on text baselines, so it sits inline with words:
///
///     HStack(alignment: .firstTextBaseline, spacing: 6) {
///         Text("Hold"); Keycap(store.settings.triggerKey); Text("to dictate")
///     }
///     Keycap("esc", size: .small)
///     Keycap(symbol: "globe", size: .large)
///
/// In the always-dark HUD, set `.environment(\.colorScheme, .dark)` on the HUD content.
struct Keycap: View {
    enum Size { case small, regular, large }

    private let text: String?
    private let symbol: String?
    let size: Size

    init(_ text: String, size: Size = .regular) {
        self.text = text
        self.symbol = nil
        self.size = size
    }

    init(symbol: String, size: Size = .regular) {
        self.text = nil
        self.symbol = symbol
        self.size = size
    }

    /// The dictation key, labelled with `keycapLabel` ("fn", "right ⌥", ...).
    init(_ key: TriggerKey, size: Size = .regular) {
        self.init(key.keycapLabel, size: size)
    }

    @Environment(\.colorScheme) private var scheme

    private var height: CGFloat {
        switch size {
        case .small: return 17
        case .regular: return 22
        case .large: return 38
        }
    }
    private var fontSize: CGFloat {
        switch size {
        case .small: return 10
        case .regular: return 12
        case .large: return 16
        }
    }
    private var hPad: CGFloat {
        switch size {
        case .small: return 4.5
        case .regular: return 6.5
        case .large: return 12
        }
    }
    private var edge: CGFloat { size == .large ? 2.5 : 1.5 }
    private var radius: CGFloat { size == .large ? 7 : Theme.Radius.keycap }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        label
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(Theme.ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, hPad)
            .frame(minWidth: height, minHeight: height)
            .background {
                ZStack {
                    // The key's side, peeking out below the face.
                    shape.fill(dark ? Color.black.opacity(0.75) : Color(hex: 0x17171A, opacity: 0.16))
                        .offset(y: edge)
                    shape.fill(dark
                               ? LinearGradient(colors: [Color(hex: 0x2B2B30), Color(hex: 0x222226)], startPoint: .top, endPoint: .bottom)
                               : LinearGradient(colors: [.white, Color(hex: 0xFAF8F4)], startPoint: .top, endPoint: .bottom))
                    shape.strokeBorder(dark ? Color.white.opacity(0.12) : Color(hex: 0x17171A, opacity: 0.13), lineWidth: 0.75)
                    if dark {
                        // Top highlight so the face reads as raised.
                        shape.inset(by: 0.75).stroke(LinearGradient(colors: [.white.opacity(0.10), .clear],
                                                                     startPoint: .top, endPoint: .center), lineWidth: 0.75)
                    }
                }
            }
            .padding(.bottom, edge)
            .accessibilityElement()
            .accessibilityLabel(text ?? symbol ?? "key")
    }

    @ViewBuilder private var label: some View {
        if let symbol {
            Image(systemName: symbol).font(.system(size: fontSize * 0.92, weight: .medium))
        } else if let text {
            Text(text)
        }
    }
}

/// Several keycaps in a row, optionally joined by "+".
///
///     KeyCombo(["⇧", "fn"], joiner: "+")
///     KeyCombo.doubleTap(.fn, size: .small)   // [fn][fn]
///     KeyCombo.shift(.fn)                     // [⇧] + [fn]
struct KeyCombo: View {
    let keys: [String]
    var joiner: String?
    var size: Keycap.Size = .regular

    init(_ keys: [String], joiner: String? = nil, size: Keycap.Size = .regular) {
        self.keys = keys
        self.joiner = joiner
        self.size = size
    }

    static func hold(_ key: TriggerKey, size: Keycap.Size = .regular) -> KeyCombo {
        KeyCombo([key.keycapLabel], size: size)
    }
    static func doubleTap(_ key: TriggerKey, size: Keycap.Size = .regular) -> KeyCombo {
        KeyCombo([label(key, size), label(key, size)], size: size)
    }
    static func shift(_ key: TriggerKey, size: Keycap.Size = .regular) -> KeyCombo {
        KeyCombo(["⇧", label(key, size)], joiner: "+", size: size)
    }
    /// Small combos sit in one-line hints beside a full-size keycap that already
    /// names the key, so they carry just the symbol ("⌥", not "right ⌥").
    private static func label(_ key: TriggerKey, _ size: Keycap.Size) -> String {
        size == .small ? key.compactKeycapLabel : key.keycapLabel
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: joiner == nil ? 3 : 4) {
            ForEach(Array(keys.enumerated()), id: \.offset) { i, key in
                if i > 0, let joiner {
                    Text(joiner)
                        .font(Theme.Font.ui(size == .large ? 14 : 10.5, .medium))
                        .foregroundStyle(Theme.ink3)
                }
                Keycap(key, size: size)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(keys.joined(separator: joiner == nil ? " " : " plus "))
    }
}

/// A key combo followed by a short dim description: `[fn][fn] hands-free`.
///
///     KeyHint(.doubleTap(key, size: .small), "hands-free")
///     KeyHint(.shift(key, size: .small), "command")
struct KeyHint: View {
    let combo: KeyCombo
    let text: String

    init(_ combo: KeyCombo, _ text: String) {
        self.combo = combo
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            combo
            Text(text).font(Theme.Font.caption).foregroundStyle(Theme.ink2)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - StatusPill

/// A small capsule with a status dot (or icon) and a word or two.
/// Semantic colors live only here and in dots.
///
///     StatusPill("Ready", kind: .positive)
///     StatusPill("Listening", kind: .ember)
///     StatusPill("Not granted", kind: .warning)
///     StatusPill("Failed to load", kind: .danger, icon: "exclamationmark.triangle.fill")
///     StatusPill("Active", kind: .ember, icon: "checkmark")
struct StatusPill: View {
    enum Kind { case neutral, positive, warning, danger, ember }

    let text: String
    var kind: Kind = .neutral
    var icon: String?

    init(_ text: String, kind: Kind = .neutral, icon: String? = nil) {
        self.text = text
        self.kind = kind
        self.icon = icon
    }

    private var tint: Color {
        switch kind {
        case .neutral: return Theme.ink3
        case .positive: return Theme.positive
        case .warning: return Theme.warning
        case .danger: return Theme.danger
        case .ember: return Theme.ember
        }
    }

    private var textColor: Color {
        switch kind {
        case .danger: return Theme.danger
        case .ember: return Theme.emberText
        default: return Theme.ink2
        }
    }

    private var fill: Color {
        switch kind {
        case .neutral: return Theme.hover
        case .ember: return Theme.emberSoft
        default: return tint.opacity(0.12)
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon).font(.system(size: 9, weight: .bold)).foregroundStyle(tint)
            } else {
                Circle().fill(tint).frame(width: 6, height: 6)
            }
            Text(text)
                .font(Theme.Font.ui(11, .medium))
                .foregroundStyle(textColor)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.leading, 7)
        .padding(.trailing, 8)
        .frame(height: 20)
        .background(Capsule().fill(fill))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - SpeedMeter

/// Four ascending bars (lit: 4 instant, 3 fast, 2 moderate, 1 slow) and the
/// latency in mono. Shows the catalog reference, so every model is compared on
/// the same footing; this Mac's median is in the tooltip. A model with no
/// reference (Apple Intelligence, custom MLX models) shows its median instead.
///
///     SpeedMeter(tier: spec.tier, ms: spec.typicalMs, measuredMs: 31, runs: 12)
///     SpeedMeter(spec: speechSpec, measured: library.speed.median(for: spec.id.speedKey))
///     SpeedMeter(spec: cleanupSpec, measured: library.speed.median(for: spec.id))
struct SpeedMeter: View {
    let tier: SpeedTier
    let ms: Int?
    var measuredMs: Int?
    var runs: Int?

    init(tier: SpeedTier, ms: Int?, measuredMs: Int? = nil, runs: Int? = nil) {
        self.tier = tier
        self.ms = ms
        self.measuredMs = measuredMs
        self.runs = runs
    }

    init(spec: SpeechModelSpec, measured: (seconds: Double, runs: Int)?) {
        self.init(tier: spec.tier, ms: spec.typicalMs,
                  measuredMs: measured.map { Int(($0.seconds * 1000).rounded()) }, runs: measured?.runs)
    }

    init(spec: CleanupModelSpec, measured: (seconds: Double, runs: Int)?) {
        self.init(tier: spec.tier, ms: spec.typicalMs,
                  measuredMs: measured.map { Int(($0.seconds * 1000).rounded()) }, runs: measured?.runs)
    }

    private var shownMs: Int? { ms ?? measuredMs }

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(0..<4, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 0.75, style: .continuous)
                        .fill(i < tier.bars ? Theme.ink2 : Theme.hairlineStrong)
                        .frame(width: 3, height: 4 + CGFloat(i) * 2.5)
                }
            }
            .frame(height: 11.5, alignment: .bottom)
            if let shownMs {
                Text("\(shownMs) ms")
                    .font(Theme.Font.mono)
                    .foregroundStyle(Theme.ink2)
                    .monospacedDigit()
            }
        }
        .help(helpText)
        .accessibilityElement()
        .accessibilityLabel("Speed: \(tier.label)\(shownMs.map { ", \($0) milliseconds" } ?? "")")
        .accessibilityHint(helpText)
    }

    private var helpText: String {
        var s = ms.map { "\(tier.label): about \($0) ms on an \(ModelCatalog.referenceChip)." }
            ?? "\(tier.label). No reference measurement for this model."
        if let measuredMs {
            s += " This Mac: \(measuredMs) ms"
            if let runs { s += ", the median of your last \(runs) runs" }
            s += "."
        }
        return s
    }
}

// MARK: - StatTile

/// A serif metric with an optional unit and an eyebrow label underneath.
/// No background; put tiles in a `Card` (see the Home page) or a row.
///
///     StatTile(value: "6,120", label: "Words")
///     StatTile(value: "148", unit: "wpm", label: "Pace")
///     StatTile(value: "42", unit: "min", label: "Saved", compact: true)   // the menu popover
struct StatTile: View {
    let value: String
    var unit: String?
    let label: String
    var compact = false

    init(value: String, unit: String? = nil, label: String, compact: Bool = false) {
        self.value = value
        self.unit = unit
        self.label = label
        self.compact = compact
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 4) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(compact ? Theme.Font.serif(19, .medium).monospacedDigit() : Theme.Font.metric)
                    .foregroundStyle(Theme.ink)
                    .tracking(-0.3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let unit {
                    Text(unit)
                        .font(Theme.Font.ui(compact ? 11 : 12.5, .medium))
                        .foregroundStyle(Theme.ink2)
                }
            }
            Text(label).textStyle(.eyebrow).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - AppIcon

/// The real icon of an app by bundle id (cached), or a generic app icon.
///
///     AppIcon(bundleID: entry.bundleID, size: 18)
///     AppIcon.isInstalled("com.tinyspeck.slackmacgap")
struct AppIcon: View {
    let bundleID: String?
    var size: CGFloat = 20

    init(bundleID: String?, size: CGFloat = 20) {
        self.bundleID = bundleID
        self.size = size
    }

    var body: some View {
        Image(nsImage: Self.icon(for: bundleID))
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    @MainActor private static var cache: [String: NSImage] = [:]
    @MainActor private static var installed: [String: Bool] = [:]

    @MainActor static func icon(for bundleID: String?) -> NSImage {
        let key = bundleID ?? ""
        if let hit = cache[key] { return hit }
        let image: NSImage
        if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSWorkspace.shared.icon(for: .applicationBundle)
        }
        cache[key] = image
        return image
    }

    /// Whether an app with this bundle id is installed (cached).
    @MainActor static func isInstalled(_ bundleID: String) -> Bool {
        if let hit = installed[bundleID] { return hit }
        let found = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
        installed[bundleID] = found
        return found
    }
}
