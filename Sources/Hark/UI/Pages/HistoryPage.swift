import SwiftUI
import HarkCore

/// History page. Environment objects only (see `HarkDependencies`); no init parameters.
///
/// Searchable (cleaned and raw text), grouped by day, lazily rendered one row
/// at a time so a full history (1000 entries) scrolls smoothly. Grouping,
/// filtering and the summary are computed once per change of the entries or
/// the query (`HistoryIndex`), never per row or per body evaluation.
struct HistoryPage: View {
    @EnvironmentObject private var history: HistoryStore
    @EnvironmentObject private var store: SettingsStore

    @State private var query = ""
    @State private var index: HistoryIndex?
    @State private var confirmingClear = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let index = self.index ?? HistoryIndex(entries: history.entries, query: query)
        PageScaffold(title: "History", subtitle: "Everything you have dictated, kept on this Mac.") {
            header
        } content: {
            if history.entries.isEmpty {
                emptyHistory
            } else {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    summary(index)
                    if !store.settings.saveHistory { savingOffNotice }
                }
                if index.items.isEmpty {
                    Card {
                        EmptyState(icon: "magnifyingglass", title: "No matches for \u{201C}\(query)\u{201D}",
                                   message: "Search looks at the written text and what Hark heard.") {
                            Button("Clear search") { query = "" }.buttonStyle(.harkSecondary)
                        }
                    }
                } else {
                    list(index)
                }
            }
        }
        .onReceive(history.$entries) { entries in
            self.index = HistoryIndex(entries: entries, query: query)
        }
        .onChange(of: query) { _, q in
            self.index = HistoryIndex(entries: history.entries, query: q)
        }
        .confirmationDialog("Clear all history?", isPresented: $confirmingClear) {
            Button("Clear \(Format.number(history.entries.count)) dictations", role: .destructive) {
                withAnimation(Theme.Motion.layout(reduceMotion: reduceMotion)) { history.clear() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes every saved dictation from this Mac. It can't be undone.")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: Theme.Space.s) {
            HarkSearchField(text: $query, prompt: "Search history")
                .frame(width: 210)
                .disabled(history.entries.isEmpty)
            HistoryMoreMenu(saveHistory: $store.settings.saveHistory,
                            canClear: !history.entries.isEmpty) { confirmingClear = true }
        }
    }

    // MARK: Summary

    private func summary(_ index: HistoryIndex) -> some View {
        let s = index.stats
        var parts: [String] = []
        if index.isFiltered {
            parts.append("\(Format.number(index.matchCount)) of \(Format.number(index.total)) dictations")
        } else {
            parts.append("\(Format.number(s.sessions)) \(s.sessions == 1 ? "dictation" : "dictations")")
        }
        guard s.sessions > 0 else { return summaryText(parts) }
        parts.append("\(Format.number(s.totalWords)) words")
        if s.wordsPerMinute > 0 { parts.append("\(Int(s.wordsPerMinute.rounded())) wpm") }
        parts.append("median \(Format.ms(s.medianLatency))")
        return summaryText(parts)
    }

    private func summaryText(_ parts: [String]) -> some View {
        Text(parts.joined(separator: " · "))
            .font(Theme.Font.mono)
            .foregroundStyle(Theme.ink2)
            .monospacedDigit()
            .padding(.horizontal, 2)
            .padding(.top, -Theme.Space.s)
            .help("Median latency is key-up to text inserted.")
    }

    private var savingOffNotice: some View {
        HStack(spacing: Theme.Space.s) {
            Image(systemName: "pause.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.ink3)
            Text("History is off. New dictations aren't saved.")
                .textStyle(.caption)
            Button { store.settings.saveHistory = true } label: {
                Text("Turn on").font(Theme.Font.caption.weight(.medium)).foregroundStyle(Theme.emberText)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
    }

    // MARK: List

    private func list(_ index: HistoryIndex) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(index.items) { item in
                switch item.kind {
                case .header(let title, let count, let isFirst):
                    SectionLabel(title) {
                        Text("\(count)").font(Theme.Font.mono).foregroundStyle(Theme.ink3)
                    }
                    .padding(.top, isFirst ? 0 : Theme.Space.xl)
                    .padding(.bottom, Theme.Space.s)
                case .row(let entry, let position):
                    HistorySegment(position: position) {
                        DictationRow(entry: entry, highlight: index.query) { delete(entry) }
                    }
                    .transition(.opacity)
                }
            }
        }
    }

    private func delete(_ entry: HistoryEntry) {
        withAnimation(Theme.Motion.layout(reduceMotion: reduceMotion)) {
            history.delete([entry.id])
        }
    }

    // MARK: Empty

    @ViewBuilder private var emptyHistory: some View {
        Card {
            if store.settings.saveHistory {
                EmptyState(icon: "clock",
                           title: "No dictations yet",
                           message: "Hold \(store.settings.triggerKey.shortLabel) anywhere and speak. Your dictations show up here.")
            } else {
                EmptyState(icon: "pause.circle",
                           title: "History is off",
                           message: "Dictations aren't saved on this Mac. Turn it on to search and copy past dictations.") {
                    Button("Turn on history") { store.settings.saveHistory = true }
                        .buttonStyle(.harkSecondary)
                }
            }
        }
    }
}

// MARK: - The … menu

private struct HistoryMoreMenu: View {
    @Binding var saveHistory: Bool
    let canClear: Bool
    let clearAll: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Menu {
            Toggle("Save history", isOn: $saveHistory)
            Divider()
            Button("Clear all…", role: .destructive, action: clearAll)
                .disabled(!canClear)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovering ? Theme.ink : Theme.ink2)
                .frame(width: 28, height: 28)
                .contentShape(shape)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(hovering ? Theme.ink : Theme.ink2)
        .fixedSize()
        .frame(width: 28, height: 28)
        .background(shape.fill(hovering ? Theme.hover : .clear))
        .hoverState($hovering)
        .help("More")
        .accessibilityLabel("More")
    }
}

// MARK: - Per-row card chrome

/// Position of a row in its day's card.
enum HistoryRowPosition: Equatable {
    case only, first, middle, last

    var isFirst: Bool { self == .only || self == .first }
    var isLast: Bool { self == .only || self == .last }
}

/// Draws one row's slice of a day card (surface, hairline sides, rounded top
/// on the first row, rounded bottom on the last, a divider between rows), so
/// the `LazyVStack` can create rows one at a time instead of a whole day's card.
private struct HistorySegment<Content: View>: View {
    let position: HistoryRowPosition
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let r = Theme.Radius.card
        let shape = UnevenRoundedRectangle(topLeadingRadius: position.isFirst ? r : 0,
                                           bottomLeadingRadius: position.isLast ? r : 0,
                                           bottomTrailingRadius: position.isLast ? r : 0,
                                           topTrailingRadius: position.isFirst ? r : 0,
                                           style: .continuous)
        content
            .overlay(alignment: .top) {
                if !position.isFirst { RowDivider() }
            }
            .clipShape(shape)
            .background {
                shape.fill(Theme.surface)
                    .shadow(color: .black.opacity(scheme == .light && position.isLast ? 0.04 : 0), radius: 0.5, x: 0, y: 1)
            }
            .overlay {
                // The card border. Open edges extend past the row and are
                // clipped away, so only sides (and the closed ends) show.
                shape.strokeBorder(Theme.hairline, lineWidth: 1)
                    .padding(.top, position.isFirst ? 0 : -2)
                    .padding(.bottom, position.isLast ? 0 : -2)
                    .clipped()
                    .allowsHitTesting(false)
            }
    }
}

// MARK: - Index

/// History grouped by day and filtered by the search query, plus the summary
/// stats for what's shown. Built once per change of entries or query.
struct HistoryIndex {
    struct Item: Identifiable {
        enum Kind {
            case header(title: String, count: Int, isFirst: Bool)
            case row(HistoryEntry, HistoryRowPosition)
        }
        let id: String
        let kind: Kind
    }

    let items: [Item]
    let stats: UsageStats
    let total: Int
    let matchCount: Int
    let isFiltered: Bool
    /// The trimmed query, or nil when not searching (rows highlight it).
    let query: String?

    init(entries: [HistoryEntry], query: String, now: Date = Date()) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // The store keeps entries newest first; grouping relies on it (one header per day).
        let sorted = zip(entries, entries.dropFirst()).allSatisfy { $0.date >= $1.date }
            ? entries : entries.sorted { $0.date > $1.date }
        let matches = q.isEmpty ? sorted : sorted.filter {
            $0.text.localizedCaseInsensitiveContains(q) || $0.raw.localizedCaseInsensitiveContains(q)
        }
        total = entries.count
        matchCount = matches.count
        isFiltered = !q.isEmpty
        self.query = q.isEmpty ? nil : q
        stats = UsageStats(entries: matches)

        // Entries are newest first; walk them once, cutting a group at each new day.
        let cal = Calendar.current
        var items: [Item] = []
        items.reserveCapacity(matches.count + 32)
        var i = 0
        while i < matches.count {
            let day = cal.startOfDay(for: matches[i].date)
            var j = i + 1
            while j < matches.count, cal.isDate(matches[j].date, inSameDayAs: day) { j += 1 }
            let count = j - i
            items.append(Item(id: "day-\(day.timeIntervalSinceReferenceDate)",
                              kind: .header(title: Format.dayHeader(day, now: now), count: count, isFirst: items.isEmpty)))
            for k in i..<j {
                let position: HistoryRowPosition = count == 1 ? .only : k == i ? .first : k == j - 1 ? .last : .middle
                items.append(Item(id: matches[k].id.uuidString, kind: .row(matches[k], position)))
            }
            i = j
        }
        self.items = items
    }
}
