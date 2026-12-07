import SwiftUI
import HarkCore

/// Every shared component in its states, on one sheet. Rendered by
/// `Hark --snapshot <dir> components`; the design system's QA page.
struct ComponentGallery: View {
    @State private var segment: CleanupLevel = .light
    @State private var smallSegment = "Week"
    @State private var filled = "Kubernetes"
    @State private var empty = ""
    @State private var focusedText = "cooper netties"
    @State private var search = ""
    @State private var searchFilled = "invoice"
    @State private var editor = ""
    @State private var editorFilled = "Thanks,\nSam"
    @State private var toggleOn = true
    @State private var toggleOff = false
    @State private var tone: Tone = .casual
    @State private var stepper = 4
    @FocusState private var focus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 36) {
            HStack {
                HarkWordmark(markSize: 24)
                Spacer()
                Text("Component gallery").textStyle(.caption)
            }
            colors
            type
            buttons
            fields
            choices
            keys
            indicators
            cardsAndRows
            marks
        }
        .padding(32)
        .frame(width: 920, alignment: .leading)
        .background(Theme.paper)
        .onAppear { focus = true }
    }

    // MARK: Sections

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Theme.Font.ui(15, .semibold)).foregroundStyle(Theme.ink)
            content()
        }
    }

    private var colors: some View {
        section("Colors") {
            let swatches: [(String, Color)] = [
                ("ember", Theme.ember), ("emberText", Theme.emberText), ("emberSoft", Theme.emberSoft),
                ("ink", Theme.ink), ("ink2", Theme.ink2), ("ink3", Theme.ink3),
                ("paper", Theme.paper), ("sidebar", Theme.sidebar), ("surface", Theme.surface), ("well", Theme.well),
                ("hairline", Theme.hairline), ("hover", Theme.hover),
                ("positive", Theme.positive), ("warning", Theme.warning), ("danger", Theme.danger), ("hudInk", Theme.hudInk),
            ]
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 8), spacing: 10) {
                ForEach(swatches, id: \.0) { name, color in
                    VStack(alignment: .leading, spacing: 4) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(color)
                            .frame(height: 40)
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.hairline))
                        Text(name).textStyle(.mono)
                    }
                }
            }
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.emberGradient).frame(width: 160, height: 28)
        }
    }

    private var type: some View {
        section("Type") {
            Card {
                Text("Page title").textStyle(.pageTitle)
                HStack(alignment: .firstTextBaseline, spacing: 24) {
                    Text("6,120").textStyle(.metric)
                    Text("148").textStyle(.metric)
                    Text("310 ms").textStyle(.mono)
                }
                Text("Can we push the design review to Friday morning? The beta goes out on Monday, so fixes need to land by Thursday.")
                    .textStyle(.transcript)
                Text("Hi Priya, thanks for sending the contract over. I've read through it.").textStyle(.transcriptLarge)
                Text("Title, 13 semibold").textStyle(.title)
                Text("Body, 13 regular. The quick brown fox jumps over the lazy dog.").textStyle(.body)
                Text("Caption, 11.5 in ink2. One line under the thing it explains.").textStyle(.caption)
                Text("Eyebrow section label").textStyle(.eyebrow)
                Text("audio 4.2 s · speech 28 ms · cleanup 61 ms (LLM) · total 310 ms").textStyle(.mono)
                Text("A link in emberText").foregroundStyle(Theme.emberText).font(Theme.Font.body)
            }
        }
    }

    private var buttons: some View {
        section("Buttons") {
            Card {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                    GridRow {
                        Text("")
                        ForEach(["normal", "hover", "pressed", "disabled"], id: \.self) { Text($0).textStyle(.eyebrow) }
                    }
                    buttonRow("Primary", .harkPrimary, title: "Grant access")
                    buttonRow("Secondary", .harkSecondary, title: "Open settings")
                    buttonRow("Ghost", .harkGhost, title: "Cancel")
                    buttonRow("Destructive", .harkDestructive, title: "Clear all…")
                    buttonRow("Link", .harkLink, title: "See all")
                }
                RowDivider(inset: 0)
                HStack(spacing: 12) {
                    Button("Small") {}.buttonStyle(.harkPrimary).controlSize(.small)
                    Button("Regular") {}.buttonStyle(.harkPrimary)
                    Button("Large") {}.buttonStyle(.harkPrimary).controlSize(.large)
                    Button { } label: { Label("Add app", systemImage: "plus") }.buttonStyle(.harkSecondary).controlSize(.small)
                    Button { } label: { Label("New snippet", systemImage: "plus") }.buttonStyle(.harkSecondary)
                    Button { } label: { Label("Download 450 MB", systemImage: "arrow.down.circle") }.buttonStyle(.harkSecondary)
                }
                RowDivider(inset: 0)
                HStack(spacing: 14) {
                    Text("IconButton").textStyle(.caption).frame(width: 90, alignment: .leading)
                    IconButton(systemName: "doc.on.doc", help: "Copy") {}
                    IconButton(systemName: "doc.on.doc", help: "Copy") {}.environment(\.harkPreviewInteraction, .hover)
                    IconButton(systemName: "doc.on.doc", help: "Copy") {}.environment(\.harkPreviewInteraction, .pressed)
                    IconButton(systemName: "trash", help: "Delete", role: .destructive) {}.environment(\.harkPreviewInteraction, .hover)
                    IconButton(systemName: "trash", help: "Delete", role: .destructive) {}.disabled(true)
                    IconButton(systemName: "ellipsis", help: "More", size: 22) {}
                    IconButton(systemName: "chevron.down", help: "Expand", size: 22) {}.environment(\.harkPreviewInteraction, .hover)
                }
            }
        }
    }

    private func buttonRow(_ name: String, _ style: HarkButtonStyle, title: String) -> some View {
        GridRow {
            Text(name).textStyle(.caption)
            Button(title) {}.buttonStyle(style)
            Button(title) {}.buttonStyle(style).environment(\.harkPreviewInteraction, .hover)
            Button(title) {}.buttonStyle(style).environment(\.harkPreviewInteraction, .pressed)
            Button(title) {}.buttonStyle(style).disabled(true)
        }
    }

    private var fields: some View {
        section("Fields") {
            Card {
                HStack(spacing: 12) {
                    TextField("Correct spelling", text: $empty).textFieldStyle(.harkField)
                    TextField("Correct spelling", text: $filled).textFieldStyle(.harkField)
                    TextField("Heard as", text: $focusedText).textFieldStyle(.harkField).focused($focus)
                    TextField("Disabled", text: $filled).textFieldStyle(.harkField).disabled(true)
                }
                HStack(spacing: 12) {
                    HarkSearchField(text: $search, prompt: "Search history").frame(width: 220)
                    HarkSearchField(text: $searchFilled).frame(width: 220)
                    Spacer()
                }
                HStack(alignment: .top, spacing: 12) {
                    HarkTextEditor(text: $editor, placeholder: "Click here, hold fn, and say something.",
                                   font: Theme.Font.transcriptLarge, minHeight: 72)
                    HarkTextEditor(text: $editorFilled, placeholder: "Expansion", minHeight: 72)
                }
                RowDivider(inset: 0)
                Text("Native controls with the ember tint").textStyle(.eyebrow)
                HStack(spacing: 18) {
                    Toggle("On", isOn: $toggleOn).toggleStyle(.switch).controlSize(.small)
                    Toggle("Off", isOn: $toggleOff).toggleStyle(.switch).controlSize(.small)
                    Toggle("Checkbox", isOn: $toggleOn).toggleStyle(.checkbox)
                    Picker("Tone", selection: $tone) {
                        ForEach(Tone.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    Stepper("Skip below \(stepper) words", value: $stepper, in: 0...20).font(Theme.Font.body)
                }
            }
        }
    }

    private var choices: some View {
        section("Choices") {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    SegmentedChoice(selection: $segment, options: CleanupLevel.allCases) { $0.shortLabel }
                        .frame(width: 260)
                    SegmentedChoice(selection: $smallSegment, options: ["Day", "Week", "Month"]) { $0 }
                        .frame(width: 200)
                        .controlSize(.small)
                    RadioMark(isSelected: true)
                    RadioMark(isSelected: false)
                }
                HStack(alignment: .top, spacing: 12) {
                    ForEach(CleanupLevel.allCases) { level in
                        ChoiceCard(isSelected: level == .light) {} content: {
                            Text(level.shortLabel).textStyle(.title)
                            Text(level.summary).textStyle(.caption).fixedSize(horizontal: false, vertical: true)
                            Text(level.latencyHint()).textStyle(.mono).padding(.top, 4)
                        }
                        .environment(\.harkPreviewInteraction, level == .full ? .hover : nil)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    ChoiceCard(isSelected: false, showsRadio: false) {} content: {
                        Text("No radio, unselected").textStyle(.title)
                    }
                    ChoiceCard(isSelected: false) {} content: {
                        Text("Disabled").textStyle(.title)
                        Text("Apple Intelligence is off.").textStyle(.caption)
                    }
                    .disabled(true)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var keys: some View {
        section("Keys") {
            Card {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Keycap("fn", size: .small)
                    Keycap("fn")
                    Keycap("fn", size: .large)
                    Keycap(symbol: "globe")
                    Keycap(symbol: "globe", size: .large)
                    Keycap("esc", size: .small)
                    Keycap(.rightOption)
                    Keycap(.rightCommand, size: .large)
                }
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    KeyCombo.hold(.fn)
                    KeyCombo.doubleTap(.fn)
                    KeyCombo.shift(.fn)
                    KeyCombo.shift(.rightOption, size: .small)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Hold").textStyle(.body)
                    Keycap(.fn)
                    Text("to dictate").textStyle(.body)
                    Spacer().frame(width: 20)
                    KeyHint(.doubleTap(.fn, size: .small), "hands-free")
                    Text("·").foregroundStyle(Theme.ink3)
                    KeyHint(.shift(.fn, size: .small), "command")
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Hold").font(Theme.Font.pageTitle).foregroundStyle(Theme.ink)
                    Keycap(.fn, size: .large)
                    Text("and speak.").font(Theme.Font.pageTitle).foregroundStyle(Theme.ink)
                }
            }
        }
    }

    private var indicators: some View {
        section("Indicators") {
            Card {
                HStack(spacing: 8) {
                    StatusPill("Ready", kind: .positive)
                    StatusPill("Listening", kind: .ember)
                    StatusPill("Loading Phonon-2…", kind: .neutral)
                    StatusPill("Not granted", kind: .warning)
                    StatusPill("Failed to load", kind: .danger, icon: "exclamationmark.triangle.fill")
                    StatusPill("Active", kind: .ember, icon: "checkmark")
                    StatusPill("command")
                }
                HStack(spacing: 22) {
                    SpeedMeter(tier: .instant, ms: 28)
                    SpeedMeter(tier: .fast, ms: 60)
                    SpeedMeter(tier: .moderate, ms: 180)
                    SpeedMeter(tier: .slow, ms: 460)
                    SpeedMeter(tier: .fast, ms: 60, measuredMs: 66, runs: 12)
                    SpeedMeter(tier: .moderate, ms: nil)
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        ProgressBar(value: 0).frame(width: 140)
                        ProgressBar(value: 0.42).frame(width: 140)
                        ProgressBar(value: 1).frame(width: 140)
                        ProgressBar(value: nil).frame(width: 140)
                    }
                }
                HStack(spacing: 10) {
                    ForEach(["com.tinyspeck.slackmacgap", "com.apple.mail", "com.apple.dt.Xcode", "com.apple.MobileSMS",
                             "com.apple.Notes", "com.apple.Safari", "com.example.not-installed"], id: \.self) { id in
                        AppIcon(bundleID: id, size: 22)
                    }
                    Text("AppIcon (last one: fallback)").textStyle(.caption)
                }
            }
            Card(padding: 0) {
                HStack(spacing: 0) {
                    StatTile(value: "6,120", label: "Words dictated").padding(16)
                    Rectangle().fill(Theme.hairline).frame(width: 1)
                    StatTile(value: "148", unit: "wpm", label: "Speaking pace").padding(16)
                    Rectangle().fill(Theme.hairline).frame(width: 1)
                    StatTile(value: "2 h 5", unit: "min", label: "Time saved").padding(16)
                    Rectangle().fill(Theme.hairline).frame(width: 1)
                    StatTile(value: "310", unit: "ms", label: "Median latency").padding(16)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 18) {
                StatTile(value: "6.1k", label: "Words", compact: true)
                StatTile(value: "148", unit: "wpm", label: "Pace", compact: true)
                StatTile(value: "42", unit: "min", label: "Saved", compact: true)
            }
            .frame(width: 300)
        }
    }

    private var cardsAndRows: some View {
        section("Cards and rows") {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 20) {
                    CardSection("Microphone") {
                        SettingRow(title: "Input", subtitle: "Used for dictation.", icon: "mic") {
                            Picker("Input", selection: .constant("default")) {
                                Text("System default").tag("default")
                            }
                            .labelsHidden().fixedSize()
                        }
                        RowDivider()
                        SettingToggle("Keep microphone warm", subtitle: "Instant start. The orange mic indicator stays on.",
                                      isOn: $toggleOff)
                        RowDivider()
                        SettingToggle("Start and stop sounds", isOn: $toggleOn)
                    }
                    CardSection("Recent") {
                        HoverRow { hovering in
                            Text(Format.time(Date())).font(Theme.Font.mono).foregroundStyle(Theme.ink3)
                            AppIcon(bundleID: "com.tinyspeck.slackmacgap", size: 18)
                            Text("Can we push the design review to Friday morning?").textStyle(.transcript).lineLimit(1)
                            Spacer()
                            IconButton(systemName: "doc.on.doc", help: "Copy") {}.opacity(hovering ? 1 : 0)
                        }
                        .environment(\.harkPreviewInteraction, .hover)
                        RowDivider()
                        HoverRow { hovering in
                            Text("9:41").font(Theme.Font.mono).foregroundStyle(Theme.ink3)
                            AppIcon(bundleID: "com.apple.mail", size: 18)
                            Text("Hi team, quick update: the beta goes out on Monday.").textStyle(.transcript).lineLimit(1)
                            Spacer()
                            StatusPill("command")
                            IconButton(systemName: "doc.on.doc", help: "Copy") {}.opacity(hovering ? 1 : 0)
                        }
                    } trailing: {
                        Button("See all") {}.buttonStyle(.harkLink)
                    }
                }
                VStack(alignment: .leading, spacing: 20) {
                    CardSection("Padded card", padding: 16) {
                        Text("A card with padding 16 and spacing 12.").textStyle(.body)
                        Text("Second line.").textStyle(.caption)
                    }
                    Card {
                        EmptyState(icon: "clock", title: "No dictations yet",
                                   message: "Hold fn anywhere and speak. Your dictations show up here.") {
                            Button("Open General") {}.buttonStyle(.harkSecondary)
                        }
                    }
                }
            }
        }
    }

    private var marks: some View {
        section("Brand mark") {
            HStack(alignment: .center, spacing: 28) {
                ForEach([HarkMark.State.idle, .listening, .processing, .loading], id: \.self) { state in
                    VStack(spacing: 8) {
                        HarkMark(size: 40, state: state)
                        Text("\(String(describing: state))").textStyle(.mono)
                    }
                }
                HarkMark(size: 18)
                HarkMark(size: 14)
                HarkWordmark()
                // The always-dark HUD: dynamic tokens must follow the forced scheme.
                HStack(spacing: 10) {
                    HarkMark(size: 22, state: .listening)
                    Text("0:04").font(Theme.Font.mono).foregroundStyle(Theme.hudDim)
                    Keycap("fn", size: .small)
                    Text("ink").foregroundStyle(Theme.ink)
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(Capsule().fill(Theme.hudInk))
                .environment(\.colorScheme, .dark)
            }
        }
    }
}

