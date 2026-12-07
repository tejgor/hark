import SwiftUI
import AppKit
import HarkCore

/// One dictation, as shown on History (full) and Home's Recent card (compact).
///
///     DictationRow(entry: e, onDelete: { history.delete([e.id]) })              // History
///     DictationRow(entry: e, style: .compact, onDelete: { ... })                // Home
///
/// Layout: time (mono, ink3) · app icon (app name as tooltip) · transcript in
/// the serif `transcript` style (selectable) · `command` pill · hover actions
/// (Copy, Delete; mirrored in the context menu) · expand chevron (full style).
/// Expanded, the row adds what Hark heard (raw transcript) and a timing strip.
///
/// The row draws no card chrome; put it in a `Card(padding: 0)` or in the
/// History page's per-row segment chrome.
struct DictationRow: View {
    enum Style { case full, compact }

    let entry: HistoryEntry
    var style: Style = .full
    /// Search text to highlight in the transcript and the raw text.
    var highlight: String?
    var onDelete: (() -> Void)?
    /// Starts expanded (used to check the expanded layout in snapshots).
    var initiallyExpanded = false

    @State private var expanded: Bool?
    @State private var hovering = false
    @State private var copied = false
    @Environment(\.harkPreviewInteraction) private var forced

    init(entry: HistoryEntry, style: Style = .full, highlight: String? = nil,
         initiallyExpanded: Bool = false, onDelete: (() -> Void)? = nil) {
        self.entry = entry
        self.style = style
        self.highlight = highlight
        self.initiallyExpanded = initiallyExpanded
        self.onDelete = onDelete
    }

    private var isExpanded: Bool { style == .full && (expanded ?? initiallyExpanded) }
    private var isHovered: Bool { hovering || forced == .hover }
    private var appName: String { entry.appName ?? "Unknown app" }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
            timeLabel
            AppIcon(bundleID: entry.bundleID, size: 18)
                .alignmentGuide(.firstTextBaseline) { DictationRowMetrics.baseline(forHeight: $0.height) }
                .help(appName)

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Text(highlighted(entry.text))
                    .textStyle(.transcript)
                    .lineLimit(isExpanded ? nil : (style == .compact ? 1 : 3))
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isExpanded {
                    details
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }

            trailing
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, style == .compact ? 9 : 11)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(isHovered ? Theme.hover : .clear)
        .contentShape(Rectangle())
        .hoverState($hovering)
        .harkAnimation(value: isExpanded)
        .contextMenu { menu }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(appName), \(Format.time(entry.date))\(entry.isCommand ? ", command" : "")")
    }

    // MARK: Pieces

    /// Time in a fixed-width column (sized to the widest time in this locale)
    /// so transcripts line up row to row.
    private var timeLabel: some View {
        ZStack(alignment: .trailing) {
            Text(DictationRowMetrics.widestTime).hidden()
            Text(timeText).foregroundStyle(Theme.ink3)
        }
        .font(Theme.Font.mono)
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
        .accessibilityHidden(true)
    }

    private var timeText: String {
        if style == .compact, !Calendar.current.isDateInToday(entry.date) {
            if Calendar.current.isDateInYesterday(entry.date) { return "Yest." }
            return entry.date.formatted(.dateTime.weekday(.abbreviated))
        }
        return Format.time(entry.date)
    }

    /// The `command` pill at rest; Copy and Delete in the same slot on hover
    /// (so revealing them never reflows the transcript); the expand chevron.
    private var trailing: some View {
        let showActions = isHovered || copied
        return HStack(spacing: 2) {
            ZStack(alignment: .trailing) {
                if entry.isCommand {
                    StatusPill("command", kind: .ember)
                        .opacity(showActions ? 0 : 1)
                        .accessibilityHidden(showActions)
                }
                HStack(spacing: 2) {
                    IconButton(systemName: copied ? "checkmark" : "doc.on.doc", help: copied ? "Copied" : "Copy") { copy(entry.text) }
                        .contentTransition(.symbolEffect(.replace))
                    if let onDelete {
                        IconButton(systemName: "trash", help: "Delete", role: .destructive) { onDelete() }
                    }
                }
                .opacity(showActions ? 1 : 0)
                .allowsHitTesting(showActions)
                .accessibilityHidden(!showActions)
            }

            if style == .full {
                IconButton(systemName: "chevron.down", help: isExpanded ? "Hide details" : "Show details") {
                    expanded = !isExpanded
                }
                .rotationEffect(.degrees(isExpanded ? 180 : 0))
            }
        }
        .alignmentGuide(.firstTextBaseline) { DictationRowMetrics.baseline(forHeight: $0.height) }
    }

    /// What Hark heard, and how long each stage took.
    private var details: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                Text("Heard")
                    .textStyle(.eyebrow)
                Text(highlighted(entry.raw.isEmpty ? "Nothing" : entry.raw))
                    .textStyle(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(timingStrip)
                .font(Theme.Font.mono)
                .foregroundStyle(Theme.ink3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.top, 2)
    }

    /// `text` with every case-insensitive match of `highlight` marked.
    private func highlighted(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        guard let highlight, !highlight.isEmpty else { return result }
        var searchStart = text.startIndex
        while let range = text.range(of: highlight, options: [.caseInsensitive, .diacriticInsensitive],
                                     range: searchStart..<text.endIndex) {
            if let attributed = Range(range, in: result) {
                result[attributed].backgroundColor = Theme.ember.opacity(0.22)
                result[attributed].foregroundColor = Theme.ink
            }
            searchStart = range.upperBound
        }
        return result
    }

    private var timingStrip: String {
        let cleanup = "cleanup \(Format.ms(entry.cleanupSeconds)) (\(entry.usedLLM ? "LLM" : "rules"))"
        return ["audio \(Format.duration(entry.audioSeconds))",
                "speech \(Format.ms(entry.asrSeconds))",
                cleanup,
                "total \(Format.ms(entry.latency))"]
            // Keep each "label value" pair together when the strip wraps.
            .map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }
            .joined(separator: " · ")
    }

    @ViewBuilder private var menu: some View {
        Button("Copy") { copy(entry.text) }
        Button("Copy raw transcript") { copy(entry.raw) }
        if style == .full {
            Button(isExpanded ? "Hide details" : "Show details") { expanded = !isExpanded }
        }
        if let onDelete {
            Divider()
            Button("Delete", role: .destructive) { onDelete() }
        }
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        withAnimation(Theme.Motion.hover) { copied = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            withAnimation(Theme.Motion.hover) { copied = false }
        }
    }
}

enum DictationRowMetrics {
    /// The widest clock time in the user's locale ("22:58" or "10:58 PM"),
    /// used to size the time column.
    static let widestTime: String = {
        var c = DateComponents()
        c.year = 2026; c.month = 1; c.day = 1; c.hour = 22; c.minute = 58
        return Format.time(Calendar.current.date(from: c) ?? Date())
    }()

    /// Baseline for a non-text view (icon, button, pill) so its vertical center
    /// sits on the middle of the transcript's first line (14pt serif:
    /// x-height center about 4.5pt above the baseline).
    static func baseline(forHeight height: CGFloat) -> CGFloat {
        height / 2 + 4.5
    }
}
