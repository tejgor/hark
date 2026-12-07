import SwiftUI
import HarkCore

/// Snippets page: a "New snippet" composer, then trigger -> expansion rows
/// (newest first) with inline edit (the same composer) and delete.
/// Environment objects only (see `HarkDependencies`); no init parameters.
struct SnippetsPage: View {
    @EnvironmentObject private var store: SettingsStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What the composer is doing: nothing, a new snippet (maybe from an
    /// example), or editing one in place.
    private enum Mode: Equatable {
        case idle
        case new(SnippetSeed)
        case edit(UUID)
    }

    @State private var mode: Mode = .idle

    private var snippets: [Snippet] { store.settings.snippets }
    private var shown: [Snippet] { Array(snippets.reversed()) }

    var body: some View {
        PageScaffold(title: "Snippets", subtitle: "Say a short phrase, get a longer text.") {
            Button { startNew(.blank) } label: {
                Label("New snippet", systemImage: "plus")
            }
            .buttonStyle(.harkSecondary)
            .disabled(isComposingNew)
            .keyboardShortcut("n", modifiers: .command)
        } content: {
            if case .new(let seed) = mode {
                Card {
                    SnippetComposer(original: nil, seed: seed, snippets: snippets,
                                    onSave: { add(trigger: $0, expansion: $1) },
                                    onCancel: { mode = .idle })
                }
                .id(seed.id)
                .transition(composerTransition)
            }
            if snippets.isEmpty {
                if !isComposingNew { emptyState.transition(.opacity) }
            } else {
                list
            }
        }
        .harkAnimation(value: mode)
        .harkAnimation(value: snippets.map(\.id))
    }

    private var isComposingNew: Bool {
        if case .new = mode { return true }
        return false
    }

    private var composerTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)
    }

    private func startNew(_ seed: SnippetSeed) {
        mode = .new(seed)
    }

    private func add(trigger: String, expansion: String) {
        store.settings.snippets.append(Snippet(trigger: trigger, expansion: expansion))
        mode = .idle
    }

    private func update(_ id: UUID, trigger: String, expansion: String) {
        if let i = store.settings.snippets.firstIndex(where: { $0.id == id }) {
            store.settings.snippets[i].trigger = trigger
            store.settings.snippets[i].expansion = expansion
        }
        mode = .idle
    }

    private func delete(_ snippet: Snippet) {
        if mode == .edit(snippet.id) { mode = .idle }
        store.settings.snippets.removeAll { $0.id == snippet.id }
    }

    // MARK: List

    private var list: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionLabel(snippets.count == 1 ? "1 snippet" : "\(snippets.count) snippets")
            Card(padding: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, snippet in
                    if index > 0 { RowDivider() }
                    if mode == .edit(snippet.id) {
                        SnippetComposer(original: snippet, seed: .blank, snippets: snippets,
                                        onSave: { update(snippet.id, trigger: $0, expansion: $1) },
                                        onCancel: { mode = .idle })
                            .padding(.horizontal, Theme.Space.l)
                            .padding(.vertical, Theme.Space.m)
                            .background(Theme.hover)
                            .transition(.opacity)
                    } else {
                        SnippetRow(snippet: snippet,
                                   onEdit: { mode = .edit(snippet.id) },
                                   onDelete: { delete(snippet) })
                            .transition(.opacity)
                    }
                }
            }
        }
    }

    // MARK: Empty state

    private var emptyState: some View {
        Card {
            EmptyState(icon: Route.snippets.symbol, title: "No snippets yet",
                       message: "Say a short phrase and Hark types the full text. Try one:") {
                HStack(spacing: Theme.Space.s) {
                    ForEach(SnippetSeed.examples) { seed in
                        Button { startNew(seed) } label: {
                            Text("\u{201C}\(seed.trigger)\u{201D}")
                        }
                        .buttonStyle(.harkSecondary)
                        .controlSize(.small)
                        .help("Start a snippet for \u{201C}\(seed.trigger)\u{201D}")
                    }
                }
            }
        }
    }
}

// MARK: - Seeds and text rules

/// How a new snippet starts: blank, or from an example (trigger filled in,
/// an example-specific placeholder for the expansion).
private struct SnippetSeed: Identifiable, Equatable {
    let id: String
    let trigger: String
    let placeholder: String

    static let blank = SnippetSeed(id: "blank", trigger: "", placeholder: "What Hark types instead")

    static let examples = [
        SnippetSeed(id: "calendar", trigger: "my calendar link", placeholder: "https://cal.com/your-name/30min"),
        SnippetSeed(id: "address", trigger: "my address", placeholder: "1 Example Street\nCity, postcode"),
        SnippetSeed(id: "signoff", trigger: "sign off", placeholder: "Thanks,\nYour name"),
    ]
}

private enum SnippetText {
    /// Trimmed, inner whitespace collapsed.
    static func cleanTrigger(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Trimmed of surrounding blank lines and spaces; inner line breaks kept.
    static func cleanExpansion(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// How Hark matches a trigger: words only, case-insensitive
    /// ("Sign-off!" and "sign off" are the same trigger).
    static func key(_ s: String) -> String {
        s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func duplicate(of trigger: String, in snippets: [Snippet], except id: UUID?) -> Snippet? {
        let k = key(trigger)
        guard !k.isEmpty else { return nil }
        return snippets.first { $0.id != id && key($0.trigger) == k }
    }

    /// Two lines at most: blank lines collapsed, "…" when there is more.
    static func preview(_ expansion: String) -> String {
        let lines = expansion.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if lines.count <= 2 { return lines.joined(separator: "\n") }
        return lines[0] + "\n" + lines[1] + "\u{2026}"
    }
}

/// Column shared by the composer's trigger field and the rows' trigger text.
private enum SnippetLayout {
    static let triggerColumn: CGFloat = 196
}

// MARK: - Composer

/// Trigger field + multi-line expansion + Cancel / Save. Used for new
/// snippets (in a card) and for editing a row in place.
private struct SnippetComposer: View {
    let original: Snippet?
    let seed: SnippetSeed
    let snippets: [Snippet]
    let onSave: (String, String) -> Void
    let onCancel: () -> Void

    @State private var trigger: String
    @State private var expansion: String
    @State private var triedSaving = false
    @FocusState private var focus: Field?

    private enum Field: Hashable { case trigger, expansion }

    init(original: Snippet?, seed: SnippetSeed, snippets: [Snippet],
         onSave: @escaping (String, String) -> Void, onCancel: @escaping () -> Void) {
        self.original = original
        self.seed = seed
        self.snippets = snippets
        self.onSave = onSave
        self.onCancel = onCancel
        _trigger = State(initialValue: original?.trigger ?? seed.trigger)
        _expansion = State(initialValue: original?.expansion ?? "")
    }

    private var cleanTrigger: String { SnippetText.cleanTrigger(trigger) }
    private var cleanExpansion: String { SnippetText.cleanExpansion(expansion) }
    private var duplicate: Snippet? { SnippetText.duplicate(of: trigger, in: snippets, except: original?.id) }
    private var canSave: Bool {
        !SnippetText.key(trigger).isEmpty && !cleanExpansion.isEmpty && duplicate == nil
    }

    /// Shown live for a duplicate; for missing fields only after a save attempt.
    private var message: String? {
        if let duplicate { return "You already have a snippet for \u{201C}\(duplicate.trigger)\u{201D}." }
        guard triedSaving else { return nil }
        if SnippetText.key(trigger).isEmpty { return "Add a phrase to say." }
        if cleanExpansion.isEmpty { return "Add the text Hark should type." }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(alignment: .top, spacing: Theme.Space.s) {
                SnippetFieldLabel(title: "When you say") {
                    TextField("my calendar link", text: $trigger)
                        .textFieldStyle(.harkField)
                        .focused($focus, equals: .trigger)
                        .onSubmit { focus = .expansion }
                        .accessibilityLabel("Trigger phrase")
                    Text("On its own or mid-sentence.")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.ink3)
                        .padding(.leading, 1)
                        .padding(.top, 2)
                }
                .frame(width: SnippetLayout.triggerColumn)
                SnippetFieldLabel(title: "Hark types") {
                    HarkTextEditor(text: $expansion, placeholder: seed.placeholder, minHeight: 64)
                        .focused($focus, equals: .expansion)
                        .accessibilityLabel("Expansion")
                }
            }
            HStack(spacing: Theme.Space.s) {
                if let message {
                    SnippetMessage(text: message).transition(.opacity)
                }
                Spacer(minLength: Theme.Space.s)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Keycap("⌘", size: .small)
                    Keycap("↩", size: .small)
                    Text("to save").font(Theme.Font.caption).foregroundStyle(Theme.ink3)
                }
                .padding(.trailing, Theme.Space.xs)
                .accessibilityHidden(true)
                Button("Cancel", action: onCancel)
                    .buttonStyle(.harkGhost)
                    .keyboardShortcut(.cancelAction)
                Button(original == nil ? "Add snippet" : "Save", action: save)
                    .buttonStyle(.harkPrimary)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(duplicate != nil)
            }
            .harkAnimation(value: message)
        }
        .onExitCommand(perform: onCancel)
        .onAppear {
            DispatchQueue.main.async { focus = trigger.isEmpty ? .trigger : .expansion }
        }
    }

    private func save() {
        guard canSave else {
            triedSaving = true
            focus = SnippetText.key(trigger).isEmpty ? .trigger : .expansion
            return
        }
        onSave(cleanTrigger, cleanExpansion)
    }
}

private struct SnippetFieldLabel<Field: View>: View {
    let title: String
    @ViewBuilder let field: Field

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(Theme.Font.caption.weight(.medium))
                .foregroundStyle(Theme.ink2)
                .padding(.leading, 1)
                .accessibilityHidden(true)
            field
        }
    }
}

private struct SnippetMessage: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.danger)
                .accessibilityHidden(true)
            Text(text).font(Theme.Font.caption).foregroundStyle(Theme.ink2).lineLimit(1)
        }
        .padding(.leading, 1)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Row

private struct SnippetRow: View {
    let snippet: Snippet
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HoverRow { hovering in
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                Text("\u{201C}\(snippet.trigger)\u{201D}")
                    .textStyle(.title)
                    .lineLimit(2)
                    .frame(width: SnippetLayout.triggerColumn, alignment: .leading)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.ink3)
                        .accessibilityHidden(true)
                    Text(SnippetText.preview(snippet.expansion))
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.ink2)
                        .lineLimit(2)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(snippet.expansion)
                }
            }
            .padding(.vertical, 3)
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
        .accessibilityLabel("\(snippet.trigger), types \(snippet.expansion)")
        .accessibilityAction(named: "Edit", onEdit)
        .accessibilityAction(named: "Delete", onDelete)
    }
}
