import SwiftUI

// Interactive controls: button styles, icon buttons, fields, segmented choice,
// choice cards, radio marks and progress bars.

/// Forces a hover/pressed look, so the component gallery can show those
/// states in a static snapshot. Not for use in pages.
enum PreviewInteraction { case hover, pressed }

private struct PreviewInteractionKey: EnvironmentKey {
    static let defaultValue: PreviewInteraction? = nil
}

extension EnvironmentValues {
    var harkPreviewInteraction: PreviewInteraction? {
        get { self[PreviewInteractionKey.self] }
        set { self[PreviewInteractionKey.self] = newValue }
    }
}

// MARK: - Buttons

/// Hark's button styles. Size follows `.controlSize`: `.small` (22pt high),
/// `.regular` (28pt, default), `.large` (34pt).
///
///     Button("Grant access") { ... }.buttonStyle(.harkPrimary)          // ember, white text
///     Button("Open settings") { ... }.buttonStyle(.harkSecondary)       // surface + hairline
///     Button("Cancel") { ... }.buttonStyle(.harkGhost)                  // text, hover background
///     Button("Clear all…", role: .destructive) { ... }.buttonStyle(.harkDestructive)
///     Button("See all") { ... }.buttonStyle(.harkLink)                  // inline ember link
///     Button { } label: { Label("Add app", systemImage: "plus") }.buttonStyle(.harkSecondary).controlSize(.small)
struct HarkButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, ghost, destructive, link }
    let kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        HarkButtonBody(label: configuration.label, isPressed: configuration.isPressed, kind: kind)
    }
}

extension ButtonStyle where Self == HarkButtonStyle {
    static var harkPrimary: HarkButtonStyle { HarkButtonStyle(kind: .primary) }
    static var harkSecondary: HarkButtonStyle { HarkButtonStyle(kind: .secondary) }
    static var harkGhost: HarkButtonStyle { HarkButtonStyle(kind: .ghost) }
    static var harkDestructive: HarkButtonStyle { HarkButtonStyle(kind: .destructive) }
    static var harkLink: HarkButtonStyle { HarkButtonStyle(kind: .link) }
}

private struct HarkButtonBody<Label: View>: View {
    let label: Label
    let isPressed: Bool
    let kind: HarkButtonStyle.Kind

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @Environment(\.harkPreviewInteraction) private var forced
    @State private var hovering = false

    private var pressed: Bool { isPressed || forced == .pressed }
    private var hovered: Bool { (hovering || forced == .hover) && isEnabled }

    private var height: CGFloat {
        switch controlSize {
        case .mini, .small: return 22
        case .large, .extraLarge: return 34
        default: return 28
        }
    }
    private var hPad: CGFloat {
        switch controlSize {
        case .mini, .small: return 8
        case .large, .extraLarge: return 16
        default: return 12
        }
    }
    private var font: Font {
        switch controlSize {
        case .mini, .small: return .system(size: 11.5, weight: .medium)
        case .large, .extraLarge: return .system(size: 14, weight: .semibold)
        default: return .system(size: 13, weight: .medium)
        }
    }
    private var radius: CGFloat { controlSize == .small || controlSize == .mini ? Theme.Radius.chip : Theme.Radius.control }

    var body: some View {
        if kind == .link {
            label
                .font(Theme.Font.body.weight(.medium))
                .foregroundStyle(Theme.emberText)
                .underline(hovered, color: Theme.emberText.opacity(0.5))
                .opacity(isEnabled ? (pressed ? 0.7 : 1) : 0.45)
                .contentShape(Rectangle())
                .hoverState($hovering)
        } else {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            label
                .font(font)
                .lineLimit(1)
                .labelStyle(HarkButtonLabelStyle())
                .foregroundStyle(foreground)
                .padding(.horizontal, hPad)
                .frame(minHeight: height)
                .background { background(shape) }
                .contentShape(shape)
                .opacity(isEnabled ? 1 : 0.45)
                .animation(Theme.Motion.hover, value: pressed)
                .hoverState($hovering)
        }
    }

    private var foreground: Color {
        switch kind {
        case .primary: return .white
        case .destructive: return Theme.danger
        case .ghost: return hovered ? Theme.ink : Theme.ink2
        default: return Theme.ink
        }
    }

    @ViewBuilder private func background(_ shape: RoundedRectangle) -> some View {
        switch kind {
        case .primary:
            shape.fill(Theme.emberGradient)
                .overlay(shape.fill(pressed ? Color.black.opacity(0.12) : hovered ? Color.white.opacity(0.08) : .clear))
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0)],
                                                           startPoint: .top, endPoint: .center), lineWidth: 1))
                .overlay(shape.strokeBorder(Color.black.opacity(0.10), lineWidth: 0.5))
        case .secondary, .destructive:
            shape.fill(Theme.surface)
                .overlay(shape.fill(pressed ? (kind == .destructive ? Theme.danger.opacity(0.16) : Theme.pressed)
                                    : hovered ? (kind == .destructive ? Theme.danger.opacity(0.09) : Theme.hover) : .clear))
                .overlay(shape.strokeBorder(Theme.hairlineStrong, lineWidth: 1))
        case .ghost:
            shape.fill(pressed ? Theme.pressed : hovered ? Theme.hover : .clear)
        case .link:
            EmptyView()
        }
    }
}

/// Icon + title with tighter spacing than the default label style.
private struct HarkButtonLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// A 26x26 icon-only button with a hover background. Always has a tooltip and
/// an accessibility label (`help`). `role: .destructive` turns the icon
/// crimson on hover.
///
///     IconButton(systemName: "doc.on.doc", help: "Copy") { copy() }
///     IconButton(systemName: "trash", help: "Delete", role: .destructive) { delete() }
///     IconButton(systemName: "ellipsis", help: "More", size: 22) { ... }
struct IconButton: View {
    let systemName: String
    let help: String
    var role: ButtonRole?
    var size: CGFloat = 26
    let action: () -> Void

    init(systemName: String, help: String, role: ButtonRole? = nil, size: CGFloat = 26, action: @escaping () -> Void) {
        self.systemName = systemName
        self.help = help
        self.role = role
        self.size = size
        self.action = action
    }

    var body: some View {
        Button(role: role, action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.48, weight: .medium))
                .frame(width: size, height: size)
        }
        .buttonStyle(IconButtonStyle(isDestructive: role == .destructive, radius: size >= 24 ? 7 : 6))
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct IconButtonStyle: ButtonStyle {
    let isDestructive: Bool
    let radius: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, isDestructive: isDestructive, radius: radius)
    }

    private struct IconButtonBody: View {
        let configuration: Configuration
        let isDestructive: Bool
        let radius: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.harkPreviewInteraction) private var forced
        @State private var hovering = false

        var body: some View {
            let hovered = (hovering || forced == .hover) && isEnabled
            let pressed = configuration.isPressed || forced == .pressed
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            configuration.label
                .foregroundStyle(!isEnabled ? Theme.ink3 : (hovered || pressed) ? (isDestructive ? Theme.danger : Theme.ink) : Theme.ink2)
                .background(shape.fill(pressed ? Theme.pressed : hovered ? Theme.hover : .clear))
                .contentShape(shape)
                .opacity(isEnabled ? 1 : 0.6)
                .hoverState($hovering)
        }
    }
}

// MARK: - Text fields

/// Hark's text field look: well background, radius 8, ember focus ring.
///
///     TextField("Correct spelling", text: $written).textFieldStyle(.harkField)
///
/// It tracks focus itself; your own `.focused($field, equals: .written)` on the
/// same field still works (verified in the component gallery).
struct HarkFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        HarkFieldChrome(height: 28) { configuration }
    }
}

extension TextFieldStyle where Self == HarkFieldStyle {
    static var harkField: HarkFieldStyle { HarkFieldStyle() }
}

/// A search field in the Hark style, with a magnifier and a clear button.
///
///     HarkSearchField(text: $query, prompt: "Search history").frame(width: 220)
struct HarkSearchField: View {
    @Binding var text: String
    var prompt: String = "Search"

    var body: some View {
        HarkFieldChrome(height: 28, leadingPadding: 7) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.ink3)
                    .accessibilityHidden(true)
                TextField(prompt, text: $text)
                if !text.isEmpty {
                    Button { text = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.ink3)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search")
                    .accessibilityLabel("Clear search")
                }
            }
        }
    }
}

/// The chrome shared by `HarkFieldStyle`, `HarkSearchField` and `HarkTextEditor`.
private struct HarkFieldChrome<Content: View>: View {
    var height: CGFloat?
    var leadingPadding: CGFloat = 9
    var radius: CGFloat = Theme.Radius.control
    @ViewBuilder let content: Content
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .textFieldStyle(.plain)
            .font(Theme.Font.body)
            .foregroundStyle(Theme.ink)
            .focused($focused)
            .padding(.leading, leadingPadding)
            .padding(.trailing, 8)
            .frame(height: height)
            .background(shape.fill(Theme.well))
            .overlay(shape.strokeBorder(focused ? Theme.ember : Theme.hairline, lineWidth: focused ? 1.5 : 1))
            .background(
                shape.inset(by: -3)
                    .stroke(Theme.emberSoft, lineWidth: focused ? 3 : 0)
                    .padding(-1.5)
            )
            .opacity(isEnabled ? 1 : 0.5)
            .animation(Theme.Motion.hover, value: focused)
    }
}

/// Multi-line text input with the `HarkField` look and a placeholder.
///
///     HarkTextEditor(text: $expansion, placeholder: "What Hark types instead", minHeight: 80)
///     HarkTextEditor(text: $tryIt, placeholder: "Click here, hold fn, and say something.",
///                    font: Theme.Font.transcriptLarge, minHeight: 96)
struct HarkTextEditor: View {
    @Binding var text: String
    var placeholder: String = ""
    var font: Font = Theme.Font.body
    var minHeight: CGFloat = 72

    var body: some View {
        HarkFieldChrome(height: nil, leadingPadding: 4) {
            TextEditor(text: $text)
                .font(font)
                .scrollContentBackground(.hidden)
                .padding(.vertical, 7)
                .frame(minHeight: minHeight)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(placeholder)
                            .font(font)
                            .foregroundStyle(Theme.ink3)
                            .padding(.leading, 5)
                            .padding(.top, 7)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        }
    }
}

// MARK: - SegmentedChoice

/// A segmented control with a sliding thumb. Segments share the width equally
/// and fill the space offered; constrain with `.frame(width:)`. Height follows
/// `.controlSize` (`.small` 24, regular 28).
///
///     SegmentedChoice(selection: $store.settings.cleanupLevel, options: CleanupLevel.allCases) { $0.shortLabel }
struct SegmentedChoice<Option: Hashable>: View {
    @Binding var selection: Option
    let options: [Option]
    let label: (Option) -> String

    @Namespace private var namespace
    @Environment(\.controlSize) private var controlSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(selection: Binding<Option>, options: [Option], label: @escaping (Option) -> String) {
        _selection = selection
        self.options = options
        self.label = label
    }

    private var height: CGFloat { controlSize == .small || controlSize == .mini ? 24 : 28 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                Segment(title: label(option), isSelected: option == selection, namespace: namespace) {
                    selection = option
                }
            }
        }
        .padding(2)
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Theme.well))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).strokeBorder(Theme.hairline))
        .animation(reduceMotion ? nil : Theme.Motion.layout, value: selection)
        .accessibilityElement(children: .contain)
    }

    private struct Segment: View {
        let title: String
        let isSelected: Bool
        let namespace: Namespace.ID
        let action: () -> Void
        @State private var hovering = false
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            Button(action: action) {
                Text(title)
                    .font(Theme.Font.ui(12, isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected || hovering ? Theme.ink : Theme.ink2)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                                .fill(Theme.surface)
                                .shadow(color: .black.opacity(scheme == .light ? 0.08 : 0.3), radius: 1, y: 0.5)
                                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                                    .strokeBorder(Theme.hairline))
                                .matchedGeometryEffect(id: "thumb", in: namespace)
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverState($hovering)
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        }
    }
}

// MARK: - ChoiceCard

/// A selectable card: selected = ember 1.5px border + emberSoft fill + filled
/// radio; unselected = hairline + empty radio; hover darkens the border.
/// Content fills the card (top-leading), so side-by-side cards in an
/// `HStack { ... }.fixedSize(horizontal: false, vertical: true)` get equal heights.
///
///     ChoiceCard(isSelected: level == .light) { level = .light } content: {
///         Text("Light").textStyle(.title)
///         Text(CleanupLevel.light.summary).textStyle(.caption)
///     }
///     ChoiceCard(isSelected: on, showsRadio: false) { ... } content: { ... }
struct ChoiceCard<Content: View>: View {
    let isSelected: Bool
    var showsRadio: Bool = true
    let action: () -> Void
    let content: Content

    init(isSelected: Bool, showsRadio: Bool = true, action: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.isSelected = isSelected
        self.showsRadio = showsRadio
        self.action = action
        self.content = content()
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                if showsRadio { RadioMark(isSelected: isSelected).padding(.top, 0.5) }
                VStack(alignment: .leading, spacing: Theme.Space.xs) { content }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .buttonStyle(ChoiceCardStyle(isSelected: isSelected))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct ChoiceCardStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        ChoiceCardBody(configuration: configuration, isSelected: isSelected)
    }

    private struct ChoiceCardBody: View {
        let configuration: Configuration
        let isSelected: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.harkPreviewInteraction) private var forced
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
            let hovered = (hovering || forced == .hover) && isEnabled
            let pressed = configuration.isPressed || forced == .pressed
            configuration.label
                .background {
                    shape.fill(Theme.surface)
                        .overlay(shape.fill(isSelected ? Theme.emberSoft : .clear))
                        .overlay(shape.fill(pressed ? Theme.hover : .clear))
                }
                .overlay {
                    shape.strokeBorder(isSelected ? Theme.ember : hovered ? Theme.ink3.opacity(0.7) : Theme.hairlineStrong,
                                       lineWidth: isSelected ? 1.5 : 1)
                }
                .contentShape(shape)
                .opacity(isEnabled ? 1 : 0.5)
                .animation(Theme.Motion.hover, value: hovered)
                .animation(Theme.Motion.hover, value: isSelected)
                .hoverState($hovering)
        }
    }
}

/// A 16pt radio mark: filled ember with a white center when selected, an
/// empty ring otherwise. For list rows that pick one of many (Models).
///
///     RadioMark(isSelected: store.settings.speechModel == spec.id)
struct RadioMark: View {
    let isSelected: Bool
    var size: CGFloat = 16

    var body: some View {
        ZStack {
            if isSelected {
                Circle().fill(Theme.ember)
                Circle().fill(.white).frame(width: size * 0.375, height: size * 0.375)
            } else {
                Circle().fill(Theme.surface)
                Circle().strokeBorder(Theme.ink3.opacity(0.8), lineWidth: 1.25)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - ProgressBar

/// A 4pt ember bar on a hairline track. `value` is 0...1; `nil` shows an
/// indeterminate shimmer (a static partial fill with Reduce Motion on).
///
///     ProgressBar(value: download.fraction)
///     ProgressBar(value: nil)
struct ProgressBar: View {
    let value: Double?
    var height: CGFloat = 4

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.harkSnapshotMode) private var snapshot

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.hairline)
                if let value {
                    Capsule()
                        .fill(Theme.ember)
                        .frame(width: max(height, geo.size.width * min(1, max(0, value))))
                        .animation(.easeOut(duration: 0.25), value: value)
                } else if reduceMotion || snapshot {
                    Capsule().fill(Theme.ember.opacity(0.55)).frame(width: geo.size.width * 0.35)
                        .offset(x: geo.size.width * 0.3)
                } else {
                    TimelineView(.animation) { context in
                        let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                        let w = geo.size.width * 0.32
                        Capsule()
                            .fill(LinearGradient(colors: [Theme.ember.opacity(0), Theme.ember, Theme.ember.opacity(0)],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: w)
                            .offset(x: -w + (geo.size.width + w) * t)
                    }
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue(value.map { Format.percent($0) } ?? "In progress")
    }
}
