import SwiftUI

// Layout components: the page frame, cards, rows, section labels, empty states.
// Controls (buttons, fields, segmented, choice cards, progress) are in
// Controls.swift; keycaps, pills, meters, stats and icons in Indicators.swift;
// the brand mark in HarkMark.swift.

// MARK: - PageScaffold

/// The frame every main-window page uses: a scrolling column (max 700 wide,
/// 36 side padding) with a serif title, a one-line subtitle and an optional
/// trailing header accessory (search field, buttons, a `…` menu).
///
///     PageScaffold(title: "History", subtitle: "Everything you have dictated.") {
///         HarkSearchField(text: $query)
///     } content: {
///         CardSection("Today") { ... }
///     }
///
/// Without an accessory: `PageScaffold(title:subtitle:) { content }`.
/// `content` is laid out in a `VStack(alignment: .leading, spacing: 24)`.
/// A `LazyVStack` inside it still renders lazily (use one for long lists).
struct PageScaffold<Trailing: View, Content: View>: View {
    let title: String
    let subtitle: String?
    let trailing: Trailing
    let content: Content

    /// Distance from the window top to the page title; clears the hidden title bar.
    static var topInset: CGFloat { 58 }
    static var maxContentWidth: CGFloat { 700 }
    static var sidePadding: CGFloat { 36 }

    init(title: String, subtitle: String? = nil,
         @ViewBuilder trailing: () -> Trailing,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                header
                content
            }
            .frame(maxWidth: Self.maxContentWidth, alignment: .leading)
            .padding(.horizontal, Self.sidePadding)
            .padding(.top, Self.topInset)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.automatic)
        .background(Theme.paper)
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: Theme.Space.l) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .textStyle(.pageTitle)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.ink2)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
    }
}

extension PageScaffold where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, subtitle: subtitle, trailing: { EmptyView() }, content: content)
    }
}

// MARK: - SectionLabel

/// Eyebrow label above a card, with an optional trailing accessory
/// (a count, a "See all" link, a small button).
///
///     SectionLabel("Recent") { Button("See all") { router.route = .history }.buttonStyle(.harkLink) }
///     SectionLabel("Microphone")
struct SectionLabel<Trailing: View>: View {
    let text: String
    let trailing: Trailing

    init(_ text: String, @ViewBuilder trailing: () -> Trailing) {
        self.text = text
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Text(text).textStyle(.eyebrow).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing.font(Theme.Font.caption)
        }
        .padding(.horizontal, 2)
    }
}

extension SectionLabel where Trailing == EmptyView {
    init(_ text: String) { self.init(text, trailing: { EmptyView() }) }
}

// MARK: - Card

/// Surface + 1px hairline + radius 12 (+ a 1px 4% shadow in light mode).
/// Content is clipped to the card shape so row hover fills meet the corners.
///
///     Card { Text("Padded content") }                       // padding 16, spacing 12
///     Card(padding: 0) { SettingRow(...); RowDivider(); SettingRow(...) }   // row list
///
/// `spacing` defaults to 12, or 0 when `padding` is 0 (row lists).
struct Card<Content: View>: View {
    let padding: CGFloat
    let spacing: CGFloat
    let content: Content

    init(padding: CGFloat = Theme.Space.l, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.spacing = spacing ?? (padding == 0 ? 0 : Theme.Space.m)
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .background(CardBackground())
    }
}

/// The card look as a background, for custom containers:
/// `.background(CardBackground())`.
struct CardBackground: View {
    var radius: CGFloat = Theme.Radius.card
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(Theme.surface)
            .shadow(color: .black.opacity(scheme == .light ? 0.04 : 0), radius: 0.5, x: 0, y: 1)
            .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 1))
    }
}

/// `SectionLabel` + `Card` in one, the usual way to start a section.
///
///     CardSection("Microphone") {
///         SettingToggle("Keep microphone warm", subtitle: "Instant start.", isOn: $store.settings.keepMicWarm)
///         RowDivider()
///         SettingToggle("Start and stop sounds", isOn: $store.settings.playSounds)
///     }
///
/// Rows by default (`padding: 0`); pass `padding: 16` for free-form content.
/// The trailing closure after `content` goes next to the label.
struct CardSection<Trailing: View, Content: View>: View {
    let title: String
    let padding: CGFloat
    let trailing: Trailing
    let content: Content

    init(_ title: String, padding: CGFloat = 0,
         @ViewBuilder content: () -> Content,
         @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.padding = padding
        self.content = content()
        self.trailing = trailing()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionLabel(title) { trailing }
            Card(padding: padding) { content }
        }
    }
}

extension CardSection where Trailing == EmptyView {
    init(_ title: String, padding: CGFloat = 0, @ViewBuilder content: () -> Content) {
        self.init(title, padding: padding, content: content, trailing: { EmptyView() })
    }
}

/// 1px hairline between rows in a `Card(padding: 0)`. Inset 16 on both sides
/// by default; `RowDivider(inset: 0)` for full bleed, `RowDivider(leading: 48)`
/// to align with text after an icon.
struct RowDivider: View {
    var leading: CGFloat
    var trailing: CGFloat

    init(inset: CGFloat = Theme.Space.l) { leading = inset; trailing = inset }
    init(leading: CGFloat, trailing: CGFloat = Theme.Space.l) { self.leading = leading; self.trailing = trailing }

    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 1)
            .padding(.leading, leading)
            .padding(.trailing, trailing)
            .accessibilityHidden(true)
    }
}

// MARK: - Rows

/// A row inside `Card(padding: 0)`: 16 horizontal padding, 44pt min height,
/// content vertically centered.
///
///     CardRow { Text("Phonon-2"); Spacer(); StatusPill("Active", kind: .ember) }
struct CardRow<Content: View>: View {
    var minHeight: CGFloat = 44
    let content: Content

    init(minHeight: CGFloat = 44, @ViewBuilder content: () -> Content) {
        self.minHeight = minHeight
        self.content = content()
    }

    var body: some View {
        HStack(spacing: Theme.Space.m) { content }
            .padding(.horizontal, Theme.Space.l)
            .padding(.vertical, Theme.Space.s)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
    }
}

/// A `CardRow` with a hover fill that tells its content whether the pointer is
/// over it, for hover-revealed actions. Always mirror those actions in
/// `.contextMenu` (hover-only actions are invisible to keyboard and VoiceOver).
///
///     HoverRow { hovering in
///         Text(entry.written).textStyle(.title)
///         Spacer()
///         IconButton(systemName: "trash", help: "Delete", role: .destructive) { delete() }
///             .opacity(hovering ? 1 : 0)
///     }
///     .contextMenu { Button("Delete", role: .destructive) { delete() } }
struct HoverRow<Content: View>: View {
    var minHeight: CGFloat = 44
    var alignment: VerticalAlignment = .center
    let content: (Bool) -> Content
    @State private var hovering = false
    @Environment(\.harkPreviewInteraction) private var forced

    init(minHeight: CGFloat = 44, alignment: VerticalAlignment = .center,
         @ViewBuilder content: @escaping (_ isHovered: Bool) -> Content) {
        self.minHeight = minHeight
        self.alignment = alignment
        self.content = content
    }

    var body: some View {
        let hovered = hovering || forced == .hover
        HStack(alignment: alignment, spacing: Theme.Space.m) { content(hovered) }
            .padding(.horizontal, Theme.Space.l)
            .padding(.vertical, Theme.Space.s)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .background(hovered ? Theme.hover : .clear)
            .contentShape(Rectangle())
            .hoverState($hovering)
    }
}

/// A setting: title (+ optional one-line ink2 subtitle, + optional SF Symbol)
/// on the left, the control on the right. 44pt min height. Use inside
/// `Card(padding: 0)` / `CardSection`, separated by `RowDivider()`.
///
///     SettingRow(title: "Input", subtitle: "Used for dictation.", icon: "mic") {
///         Picker("Input", selection: $uid) { ... }.labelsHidden().fixedSize()
///     }
struct SettingRow<Control: View>: View {
    let title: String
    let subtitle: String?
    let icon: String?
    let control: Control

    init(title: String, subtitle: String? = nil, icon: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.control = control()
    }

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.ink2)
                    .frame(width: 20)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).textStyle(.body)
                if let subtitle {
                    Text(subtitle).textStyle(.caption).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Theme.Space.m)
            control
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.s + 1)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension SettingRow where Control == EmptyView {
    init(title: String, subtitle: String? = nil, icon: String? = nil) {
        self.init(title: title, subtitle: subtitle, icon: icon, control: { EmptyView() })
    }
}

/// `SettingRow` with a native switch, the most common setting.
///
///     SettingToggle("Launch at login", isOn: $launchAtLogin)
///     SettingToggle("Keep microphone warm", subtitle: "Instant start. The orange mic indicator stays on.",
///                   icon: "mic", isOn: $store.settings.keepMicWarm)
struct SettingToggle: View {
    let title: String
    var subtitle: String?
    var icon: String?
    @Binding var isOn: Bool

    init(_ title: String, subtitle: String? = nil, icon: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        _isOn = isOn
    }

    var body: some View {
        SettingRow(title: title, subtitle: subtitle, icon: icon) {
            Toggle(title, isOn: $isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
    }
}

// MARK: - EmptyState

/// Centered icon + title + one-line message + optional action, for empty
/// lists. Place it inside a `Card` or directly in the page.
///
///     EmptyState(icon: "clock", title: "No dictations yet",
///                message: "Hold fn anywhere and speak. Your dictations show up here.")
///     EmptyState(icon: "magnifyingglass", title: "No matches", message: "Try fewer words.") {
///         Button("Clear search") { query = "" }.buttonStyle(.harkSecondary)
///     }
struct EmptyState<Action: View>: View {
    let icon: String
    let title: String
    let message: String?
    let action: Action

    init(icon: String, title: String, message: String? = nil, @ViewBuilder action: () -> Action) {
        self.icon = icon
        self.title = title
        self.message = message
        self.action = action()
    }

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Theme.ember)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Theme.emberSoft))
                .accessibilityHidden(true)
            VStack(spacing: Theme.Space.xs) {
                Text(title)
                    .font(Theme.Font.ui(15, .semibold))
                    .foregroundStyle(Theme.ink)
                if let message {
                    Text(message)
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.ink2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 340)
                }
            }
            action.padding(.top, Theme.Space.xs)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Space.xxl)
        .padding(.horizontal, Theme.Space.l)
    }
}

extension EmptyState where Action == EmptyView {
    init(icon: String, title: String, message: String? = nil) {
        self.init(icon: icon, title: title, message: message, action: { EmptyView() })
    }
}

// MARK: - Hover

extension View {
    /// Tracks pointer hover into `binding`, animated with `Theme.Motion.hover`.
    ///
    ///     @State private var hovering = false
    ///     row.background(hovering ? Theme.hover : .clear).hoverState($hovering)
    func hoverState(_ binding: Binding<Bool>) -> some View {
        onHover { inside in
            withAnimation(Theme.Motion.hover) { binding.wrappedValue = inside }
        }
    }
}
