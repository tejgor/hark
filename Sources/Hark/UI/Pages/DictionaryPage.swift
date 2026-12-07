import SwiftUI
import HarkCore

/// Dictionary page: a composer for new entries, then the entries (newest
/// first) with their "heard as" variants, inline edit and delete.
/// Environment objects only (see `HarkDependencies`); no init parameters.
struct DictionaryPage: View {
    @EnvironmentObject private var store: SettingsStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var written = ""
    @State private var spoken = ""
    @State private var filter = ""
    @State private var editingID: UUID?
    @FocusState private var focus: DictionaryField?

    /// Show the filter field from this many entries on.
    private static let filterThreshold = 10

    private var entries: [DictionaryEntry] { store.settings.dictionary }

    /// Newest first (entries are appended, so the stored order reversed).
    private var shown: [DictionaryEntry] {
        let newestFirst = Array(entries.reversed())
        let query = filter.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return newestFirst }
        return newestFirst.filter { entry in
            entry.written.localizedCaseInsensitiveContains(query)
                || entry.spoken.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    private var draftWritten: String { DictionaryText.clean(written) }
    private var duplicate: DictionaryEntry? { DictionaryText.duplicate(of: draftWritten, in: entries) }
    private var canAdd: Bool { !draftWritten.isEmpty && duplicate == nil }

    var body: some View {
        PageScaffold(title: "Dictionary", subtitle: "Names and jargon Hark should always spell right.") {
            composer
            if entries.isEmpty {
                emptyState
            } else {
                list
            }
        }
        .harkAnimation(value: entries.map(\.id))
        .harkAnimation(value: editingID)
    }

    // MARK: Composer

    private var composer: some View {
        Card {
            HStack(alignment: .bottom, spacing: Theme.Space.s) {
                DictionaryFieldLabel(title: "Correct spelling") {
                    TextField("GitHub", text: $written)
                        .textFieldStyle(.harkField)
                        .focused($focus, equals: .written)
                        .onSubmit(add)
                        .accessibilityLabel("Correct spelling")
                }
                .frame(width: DictionaryLayout.writtenColumn)
                DictionaryFieldLabel(title: "Heard as", note: "optional, comma-separated") {
                    TextField("get hub, git hub", text: $spoken)
                        .textFieldStyle(.harkField)
                        .focused($focus, equals: .spoken)
                        .onSubmit(add)
                        .accessibilityLabel("Heard as, optional, separated by commas")
                }
                Button("Add", action: add)
                    .buttonStyle(.harkPrimary)
                    .disabled(!canAdd)
            }
            if let duplicate {
                DictionaryMessage(text: "\u{201C}\(duplicate.written)\u{201D} is already in your dictionary.") {
                    Button("Edit it") { edit(duplicate) }
                        .buttonStyle(.plain)
                        .font(Theme.Font.caption.weight(.medium))
                        .foregroundStyle(Theme.emberText)
                }
                .transition(.opacity)
            }
        }
        .harkAnimation(value: duplicate?.id)
    }

    private func add() {
        let word = draftWritten
        guard !word.isEmpty, duplicate == nil else { return }
        let entry = DictionaryEntry(written: word, spoken: DictionaryText.variants(spoken, excluding: word))
        store.settings.dictionary.append(entry)
        written = ""
        spoken = ""
        filter = ""
        focus = .written
    }

    private func edit(_ entry: DictionaryEntry) {
        filter = ""
        editingID = entry.id
    }

    // MARK: List

    private var list: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionLabel(countLabel) {
                if entries.count >= Self.filterThreshold {
                    HarkSearchField(text: $filter, prompt: "Filter").frame(width: 180)
                }
            }
            Card(padding: 0) {
                let rows = shown
                if rows.isEmpty {
                    Text("Nothing matches \u{201C}\(filter)\u{201D}.")
                        .textStyle(.caption)
                        .frame(maxWidth: .infinity, minHeight: 56)
                } else {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { RowDivider() }
                        if editingID == entry.id {
                            DictionaryEditRow(entry: entry, entries: entries,
                                              onSave: { save($0) },
                                              onCancel: { editingID = nil })
                                .transition(.opacity)
                        } else {
                            DictionaryRow(entry: entry,
                                          onEdit: { editingID = entry.id },
                                          onDelete: { delete(entry) })
                                .transition(.opacity)
                        }
                    }
                }
            }
        }
    }

    private var countLabel: String {
        let total = entries.count
        let noun = total == 1 ? "entry" : "entries"
        let query = filter.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty { return "\(shown.count) of \(total) \(noun)" }
        return "\(total) \(noun)"
    }

    private func save(_ entry: DictionaryEntry) {
        if let i = store.settings.dictionary.firstIndex(where: { $0.id == entry.id }) {
            store.settings.dictionary[i] = entry
        }
        editingID = nil
    }

    private func delete(_ entry: DictionaryEntry) {
        if editingID == entry.id { editingID = nil }
        store.settings.dictionary.removeAll { $0.id == entry.id }
    }

    // MARK: Empty state

    private var emptyState: some View {
        Card {
            EmptyState(icon: Route.dictionary.symbol, title: "Teach Hark your words",
                       message: "Add words the speech model gets wrong. Try one:") {
                HStack(spacing: Theme.Space.s) {
                    ForEach(DictionaryExample.all, id: \.written) { example in
                        DictionaryExampleButton(example: example) {
                            written = example.written
                            spoken = example.spoken
                            focus = .written
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Layout and text rules

private enum DictionaryField: Hashable { case written, spoken }

private enum DictionaryLayout {
    /// The correct-spelling column: composer field, edit field and row text share it,
    /// so "heard as" lines up from the composer down through every row.
    static let writtenColumn: CGFloat = 196
}

private enum DictionaryText {
    /// Trimmed, inner whitespace collapsed to single spaces.
    static func clean(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// "cooper netties, Cube or nettys ,," -> ["cooper netties", "Cube or nettys"]:
    /// trimmed, empties and case-insensitive repeats dropped, and the written form
    /// itself dropped (the entry already fixes its casing).
    static func variants(_ s: String, excluding written: String) -> [String] {
        var seen: Set<String> = [written.lowercased()]
        var out: [String] = []
        for part in s.split(separator: ",") {
            let v = clean(String(part))
            guard !v.isEmpty, seen.insert(v.lowercased()).inserted else { continue }
            out.append(v)
        }
        return out
    }

    /// The entry already spelled `written` (case-insensitive), other than `id`.
    static func duplicate(of written: String, in entries: [DictionaryEntry], except id: UUID? = nil) -> DictionaryEntry? {
        guard !written.isEmpty else { return nil }
        return entries.first { $0.id != id && clean($0.written).caseInsensitiveCompare(written) == .orderedSame }
    }
}

private struct DictionaryExample {
    let written: String
    let spoken: String

    static let all = [
        DictionaryExample(written: "Kubernetes", spoken: "cooper netties"),
        DictionaryExample(written: "Anthropic", spoken: "and tropic"),
        DictionaryExample(written: "PostgreSQL", spoken: "post gress"),
    ]
}

// MARK: - Pieces

/// A small label above a field, with an optional dimmer note.
private struct DictionaryFieldLabel<Field: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let field: Field

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text(title).font(Theme.Font.caption.weight(.medium)).foregroundStyle(Theme.ink2)
                if let note { Text(note).font(Theme.Font.caption).foregroundStyle(Theme.ink3) }
            }
            .padding(.leading, 1)
            .accessibilityHidden(true)
            field
        }
    }
}

/// One-line validation message: crimson icon, ink2 text, optional action.
private struct DictionaryMessage<Action: View>: View {
    let text: String
    @ViewBuilder let action: Action

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.danger)
                .accessibilityHidden(true)
            Text(text).font(Theme.Font.caption).foregroundStyle(Theme.ink2).lineLimit(1)
            action
        }
        .padding(.leading, 1)
        .accessibilityElement(children: .combine)
    }
}

/// A "heard as" variant.
private struct DictionaryChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.Font.ui(12))
            .foregroundStyle(Theme.ink2)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).fill(Theme.well))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous).strokeBorder(Theme.hairline))
    }
}

/// Tappable example in the empty state: `Kubernetes ← cooper netties`.
private struct DictionaryExampleButton: View {
    let example: DictionaryExample
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(example.written).foregroundStyle(Theme.ink)
                Image(systemName: "arrow.left")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.ink3)
                Text(example.spoken).fontWeight(.regular).foregroundStyle(Theme.ink2)
            }
        }
        .buttonStyle(.harkSecondary)
        .controlSize(.small)
        .help("Fill in this example")
        .accessibilityLabel("\(example.written), heard as \(example.spoken)")
    }
}

/// Wraps chips onto as many lines as they need.
private struct DictionaryFlow: Layout {
    var spacing: CGFloat = 4
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = lines.map(\.width).max() ?? 0
        let height = lines.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, lines.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for (index, size) in line.items {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + lineSpacing
        }
    }

    private struct Line {
        var items: [(Int, CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Line] {
        var lines: [Line] = []
        var line = Line()
        for (index, subview) in subviews.enumerated() {
            var size = subview.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            let needed = line.items.isEmpty ? size.width : line.width + spacing + size.width
            if needed > width, !line.items.isEmpty {
                lines.append(line)
                line = Line()
            }
            line.width = line.items.isEmpty ? size.width : line.width + spacing + size.width
            line.height = max(line.height, size.height)
            line.items.append((index, size))
        }
        if !line.items.isEmpty { lines.append(line) }
        return lines
    }
}

// MARK: - Rows

private struct DictionaryRow: View {
    let entry: DictionaryEntry
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HoverRow { hovering in
            HStack(alignment: .top, spacing: Theme.Space.s) {
                Text(entry.written)
                    .textStyle(.title)
                    .lineLimit(2)
                    .frame(minHeight: 20)
                    .frame(width: DictionaryLayout.writtenColumn, alignment: .leading)
                variants
            }
            .padding(.vertical, 2)
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                IconButton(systemName: "pencil", help: "Edit", action: onEdit)
                IconButton(systemName: "trash", help: "Delete", role: .destructive, action: onDelete)
            }
            .opacity(hovering ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onEdit)
        .contextMenu {
            Button("Edit", action: onEdit)
            Divider()
            Button("Delete", role: .destructive, action: onDelete)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityAction(named: "Edit", onEdit)
        .accessibilityAction(named: "Delete", onDelete)
    }

    @ViewBuilder private var variants: some View {
        if entry.spoken.isEmpty {
            Text("Spelling only")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.ink3)
                .frame(minHeight: 20)
                .help("No variants: Hark fixes the capitalization and uses it as a spelling hint.")
        } else {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "arrow.left")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.ink3)
                    .frame(height: 20)
                    .help("Heard as")
                DictionaryFlow {
                    ForEach(entry.spoken, id: \.self) { DictionaryChip(text: $0) }
                }
            }
        }
    }

    private var accessibilityText: String {
        entry.spoken.isEmpty ? entry.written
            : "\(entry.written), heard as \(entry.spoken.joined(separator: ", "))"
    }
}

/// The row in edit mode: the composer's two fields in the same columns,
/// Cancel (Esc) and Save (Return).
private struct DictionaryEditRow: View {
    let entry: DictionaryEntry
    let entries: [DictionaryEntry]
    let onSave: (DictionaryEntry) -> Void
    let onCancel: () -> Void

    @State private var written: String
    @State private var spoken: String
    @FocusState private var focus: DictionaryField?

    init(entry: DictionaryEntry, entries: [DictionaryEntry],
         onSave: @escaping (DictionaryEntry) -> Void, onCancel: @escaping () -> Void) {
        self.entry = entry
        self.entries = entries
        self.onSave = onSave
        self.onCancel = onCancel
        _written = State(initialValue: entry.written)
        _spoken = State(initialValue: entry.spoken.joined(separator: ", "))
    }

    private var draft: String { DictionaryText.clean(written) }
    private var duplicate: DictionaryEntry? { DictionaryText.duplicate(of: draft, in: entries, except: entry.id) }
    private var canSave: Bool { !draft.isEmpty && duplicate == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.s) {
                TextField("Correct spelling", text: $written)
                    .textFieldStyle(.harkField)
                    .focused($focus, equals: .written)
                    .onSubmit(save)
                    .frame(width: DictionaryLayout.writtenColumn)
                    .accessibilityLabel("Correct spelling")
                TextField("Heard as (optional, comma-separated)", text: $spoken)
                    .textFieldStyle(.harkField)
                    .focused($focus, equals: .spoken)
                    .onSubmit(save)
                    .accessibilityLabel("Heard as, optional, separated by commas")
                Button("Cancel", action: onCancel)
                    .buttonStyle(.harkGhost)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .buttonStyle(.harkPrimary)
                    .disabled(!canSave)
            }
            if let duplicate {
                DictionaryMessage(text: "\u{201C}\(duplicate.written)\u{201D} is already in your dictionary.") { EmptyView() }
            } else if draft.isEmpty {
                DictionaryMessage(text: "The correct spelling can\u{2019}t be empty.") { EmptyView() }
            }
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, 10)
        .background(Theme.hover)
        .onExitCommand(perform: onCancel)
        .onAppear {
            DispatchQueue.main.async { focus = .written }
        }
    }

    private func save() {
        guard canSave else { return }
        var updated = entry
        updated.written = draft
        updated.spoken = DictionaryText.variants(spoken, excluding: draft)
        onSave(updated)
    }
}
