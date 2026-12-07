import SwiftUI
import Charts
import HarkCore

/// Home page. Environment objects only (see `HarkDependencies`); no init parameters.
///
/// "What's my status, is this working, how much am I using it": a hero with
/// the hotkey and live status, a setup checklist while anything is missing,
/// usage stats with a 14-day chart, a try-it box and the last few dictations.
struct HomePage: View {
    @EnvironmentObject private var controller: DictationController
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var history: HistoryStore
    @EnvironmentObject private var permissions: PermissionsModel
    @EnvironmentObject private var router: Router

    /// "Press 🌐 key to: Do Nothing" can't be detected; the user dismisses the tip.
    @AppStorage("HarkHome.fnKeyTipDismissed") private var fnTipDismissed = false
    /// Stats and chart buckets, rebuilt only when the history changes (the page
    /// body re-evaluates on every mic-level tick while dictating).
    @State private var stats: HomeStats?
    @State private var tryText = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var key: TriggerKey { store.settings.triggerKey }
    private var showsFnTip: Bool { key == .fn && !fnTipDismissed }

    private var modelState: HomeModelState {
        if controller.activeSpeechModel != nil { return .ready }
        if case .error(let message) = controller.phase { return .failed(message) }
        let download = controller.speechDownload
        let label = download?.label ?? controller.phase.detail ?? "Loading the speech model…"
        let fraction = download.flatMap { $0.fraction < 1 ? $0.fraction : nil }
        return .working(label: label, fraction: fraction)
    }

    private var setupComplete: Bool {
        permissions.microphone && permissions.accessibility && modelState == .ready
    }

    var body: some View {
        let stats = self.stats ?? HomeStats(entries: history.entries)
        PageScaffold(title: "Home", subtitle: "Your dictation at a glance.") {
            HomeHero(key: key, phase: controller.phase, download: controller.speechDownload,
                     openModels: { router.route = .models },
                     showsFnTip: setupComplete && showsFnTip,
                     openKeyboardSettings: { permissions.openKeyboardSettings() },
                     dismissFnTip: dismissFnTip)
            if !setupComplete {
                setupSection
                    .transition(.asymmetric(insertion: .opacity,
                                            removal: .opacity.combined(with: .scale(scale: 0.98, anchor: .top))))
            }
            usageSection(stats)
            tryItSection
            recentSection
        }
        .animation(Theme.Motion.layout(reduceMotion: reduceMotion), value: setupComplete)
        .onReceive(history.$entries) { entries in
            self.stats = HomeStats(entries: entries)
        }
    }

    private func dismissFnTip() {
        withAnimation(Theme.Motion.layout(reduceMotion: reduceMotion)) { fnTipDismissed = true }
    }

    // MARK: Setup

    private var setupSection: some View {
        let micDone = permissions.microphone
        let axDone = permissions.accessibility
        let model = modelState
        var steps = [micDone, axDone, model == .ready]
        if key == .fn { steps.append(fnTipDismissed) }
        let done = steps.filter { $0 }.count
        // The first unfinished step that the user can act on gets the primary button.
        let primary: Int? = !micDone ? 0 : !axDone ? 1 : nil

        return CardSection("Finish setting up") {
            HomeSetupRow(state: micDone ? .done : .todo,
                         title: "Microphone access",
                         reason: "Hark listens only while you dictate.") {
                if !micDone {
                    Button(permissions.microphoneUndetermined ? "Allow" : "Open Settings") { permissions.grantMicrophone() }
                        .buttonStyle(HarkButtonStyle(kind: primary == 0 ? .primary : .secondary))
                }
            }
            RowDivider(leading: 46)
            HomeSetupRow(state: axDone ? .done : .todo,
                         title: "Accessibility access",
                         reason: "Lets Hark notice the hotkey and paste text where you're typing.") {
                if !axDone {
                    Button("Open Settings") { permissions.grantAccessibility() }
                        .buttonStyle(HarkButtonStyle(kind: primary == 1 ? .primary : .secondary))
                }
            }
            RowDivider(leading: 46)
            modelRow(model)
            if key == .fn {
                RowDivider(leading: 46)
                HomeSetupRow(state: fnTipDismissed ? .done : .todo, title: nil,
                             reason: "So pressing fn doesn't also open the emoji picker.") {
                    if !fnTipDismissed {
                        HStack(spacing: Theme.Space.s) {
                            Button("Mark done", action: dismissFnTip).buttonStyle(.harkGhost)
                            Button("Open Settings") { permissions.openKeyboardSettings() }.buttonStyle(.harkSecondary)
                        }
                    }
                } titleView: {
                    HomeFnTipTitle()
                }
            }
        } trailing: {
            Text("\(done) of \(steps.count) done")
                .font(Theme.Font.mono)
                .foregroundStyle(Theme.ink3)
        }
    }

    @ViewBuilder private func modelRow(_ model: HomeModelState) -> some View {
        switch model {
        case .ready:
            HomeSetupRow(state: .done, title: "Speech model ready",
                         reason: "\(store.settings.speechModelName) runs on this Mac. Nothing leaves it.") { EmptyView() }
        case .working(let label, let fraction):
            HomeSetupRow(state: .progress(fraction), title: "Speech model",
                         reason: "\(label.trimmingCharacters(in: CharacterSet(charactersIn: "…."))). It runs on this Mac, so nothing you say leaves it.") {
                if let fraction {
                    Text(Format.percent(fraction))
                        .font(Theme.Font.mono)
                        .foregroundStyle(Theme.ink2)
                        .monospacedDigit()
                }
            }
        case .failed:
            HomeSetupRow(state: .failed, title: "Speech model didn't load",
                         reason: "Download it again or pick another model.") {
                Button("Open Models") { router.route = .models }.buttonStyle(.harkSecondary)
            }
        }
    }

    // MARK: Usage

    private func usageSection(_ stats: HomeStats) -> some View {
        let u = stats.usage
        let saved = u.sessions > 0 ? HomeStats.savedParts(minutes: u.minutesSaved()) : (value: "–", unit: "")
        return VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionLabel("Usage")
            Card(padding: 0) {
                HStack(spacing: 0) {
                    StatTile(value: Format.number(u.totalWords), label: "Words dictated").padding(Theme.Space.l)
                    HomeVerticalRule()
                    StatTile(value: u.wordsPerMinute > 0 ? "\(Int(u.wordsPerMinute.rounded()))" : "–",
                             unit: u.wordsPerMinute > 0 ? "wpm" : nil, label: "Speaking pace")
                        .padding(Theme.Space.l)
                    HomeVerticalRule()
                    StatTile(value: saved.value, unit: saved.unit.isEmpty ? nil : saved.unit, label: "Time saved")
                        .padding(Theme.Space.l)
                        .help("Compared with typing at 40 words per minute.")
                    HomeVerticalRule()
                    StatTile(value: u.sessions > 0 ? "\(Int((u.medianLatency * 1000).rounded()))" : "–",
                             unit: u.sessions > 0 ? "ms" : nil, label: "Median latency")
                        .padding(Theme.Space.l)
                        .help("From releasing the key to the text appearing.")
                }
                .fixedSize(horizontal: false, vertical: true)
                RowDivider(inset: 0)
                HomeWordsChart(days: stats.days)
                    .padding(.horizontal, Theme.Space.l)
                    .padding(.top, Theme.Space.m)
                    .padding(.bottom, Theme.Space.m)
            }
        }
    }

    // MARK: Try it

    private var tryItSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionLabel("Try it") {
                if !tryText.isEmpty {
                    Button("Clear") { tryText = "" }.buttonStyle(.harkLink).font(Theme.Font.caption)
                }
            }
            HarkTextEditor(text: $tryText,
                           placeholder: "Click here, hold \(key.shortLabel), and say something.",
                           font: Theme.Font.transcriptLarge, minHeight: 76)
        }
    }

    // MARK: Recent

    @ViewBuilder private var recentSection: some View {
        let recent = Array(history.entries.prefix(4))
        if recent.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionLabel("Recent")
                Card {
                    if store.settings.saveHistory {
                        EmptyState(icon: "text.bubble", title: "Nothing dictated yet",
                                   message: "Your last few dictations show up here, ready to copy.")
                    } else {
                        EmptyState(icon: "pause.circle", title: "History is off",
                                   message: "Dictations aren't saved, so there's nothing to show here.") {
                            Button("Open History") { router.route = .history }.buttonStyle(.harkSecondary)
                        }
                    }
                }
            }
        } else {
            CardSection("Recent") {
                ForEach(Array(recent.enumerated()), id: \.element.id) { i, entry in
                    if i > 0 { RowDivider() }
                    DictationRow(entry: entry, style: .compact) {
                        withAnimation(Theme.Motion.layout(reduceMotion: reduceMotion)) { history.delete([entry.id]) }
                    }
                }
            } trailing: {
                Button("See all") { router.route = .history }.buttonStyle(.harkLink).font(Theme.Font.caption)
            }
        }
    }
}

// MARK: - Hero

private struct HomeHero: View {
    let key: TriggerKey
    let phase: DictationController.Phase
    let download: DictationController.DownloadStatus?
    let openModels: () -> Void
    let showsFnTip: Bool
    let openKeyboardSettings: () -> Void
    let dismissFnTip: () -> Void

    var body: some View {
        Card(padding: 0) {
            HStack(alignment: .top, spacing: Theme.Space.l) {
                VStack(alignment: .leading, spacing: 14) {
                    headline
                    subline
                }
                Spacer(minLength: 0)
                pill
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 20)

            if showsFnTip {
                RowDivider(inset: 0)
                fnTip
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder private var headline: some View {
        switch phase {
        case .loading:
            Text("Getting ready…").textStyle(.pageTitle)
        case .error:
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.danger)
                Text("Hark can't listen yet.").textStyle(.pageTitle)
            }
        default:
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Hold")
                Keycap(key, size: .large)
                Text("and speak.")
            }
            .textStyle(.pageTitle)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Hold \(key.shortLabel) and speak.")
        }
    }

    @ViewBuilder private var subline: some View {
        switch phase {
        case .loading(let message):
            VStack(alignment: .leading, spacing: 10) {
                let fraction = download.flatMap { $0.fraction < 1 ? $0.fraction : nil }
                HStack(spacing: 10) {
                    ProgressBar(value: fraction).frame(maxWidth: 260)
                    Text(fraction.map { "\(message) \(Format.percent($0))" } ?? message)
                        .textStyle(.caption)
                        .lineLimit(1)
                }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("Then hold")
                    Keycap(key, size: .small)
                    Text("anywhere and speak.")
                }
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.ink3)
            }
        case .error(let message):
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                Text(message)
                    .textStyle(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Models", action: openModels)
                    .buttonStyle(.harkSecondary)
                    .controlSize(.small)
            }
        default:
            HStack(spacing: Theme.Space.l) {
                KeyHint(.doubleTap(key, size: .small), "hands-free")
                KeyHint(.shift(key, size: .small), "command on selected text")
            }
        }
    }

    private var pill: some View {
        let text: String
        switch phase {
        case .loading: text = "Loading"
        default: text = phase.statusLabel
        }
        return StatusPill(text, kind: phase.pillKind)
            .padding(.top, 4)
    }

    private var fnTip: some View {
        HStack(alignment: .center, spacing: Theme.Space.s) {
            Image(systemName: "lightbulb")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Theme.ink3)
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("Set")
                Text("Press").foregroundStyle(Theme.ink)
                Keycap(symbol: "globe", size: .small)
                Text("key to: Do Nothing").foregroundStyle(Theme.ink)
                Text("so fn doesn't open emoji.")
            }
            .font(Theme.Font.caption)
            .foregroundStyle(Theme.ink2)
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Tip: set Press globe key to Do Nothing, so fn doesn't open emoji.")
            Spacer(minLength: Theme.Space.s)
            Button("Keyboard Settings", action: openKeyboardSettings)
                .buttonStyle(.harkGhost)
                .controlSize(.small)
            IconButton(systemName: "xmark", help: "Dismiss tip", size: 20, action: dismissFnTip)
        }
    }
}

// MARK: - Setup rows

private enum HomeModelState: Equatable {
    case ready
    case working(label: String, fraction: Double?)
    case failed(String)
}

private enum HomeSetupMarkState: Equatable {
    case todo, done, failed
    case progress(Double?)
}

/// One checklist row: state mark, title, one-line reason, action at the right,
/// optional footer (progress) under the text.
private struct HomeSetupRow<Action: View, Footer: View, TitleView: View>: View {
    let state: HomeSetupMarkState
    let title: String?
    let reason: String
    let action: Action
    let footer: Footer
    let titleView: TitleView

    init(state: HomeSetupMarkState, title: String?, reason: String,
         @ViewBuilder action: () -> Action,
         @ViewBuilder footer: () -> Footer = { EmptyView() },
         @ViewBuilder titleView: () -> TitleView = { EmptyView() }) {
        self.state = state
        self.title = title
        self.reason = reason
        self.action = action()
        self.footer = footer()
        self.titleView = titleView()
    }

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.m) {
            HomeSetupMark(state: state)
                .accessibilityLabel(state == .done ? "Done" : state == .failed ? "Failed" : "Not done")
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if let title { Text(title) } else { titleView }
                }
                .font(Theme.Font.body.weight(.medium))
                .foregroundStyle(state == .done ? Theme.ink2 : Theme.ink)
                Text(reason)
                    .textStyle(.caption)
                    .foregroundStyle(state == .done ? Theme.ink3 : Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                footer
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            action.controlSize(.small)
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// "Press [globe] key to: Do Nothing", the macOS setting's own wording.
private struct HomeFnTipTitle: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("Set \u{201C}Press")
            Keycap(symbol: "globe", size: .small)
            Text("key to\u{201D} to Do Nothing")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Set Press globe key to, to Do Nothing")
    }
}

/// Ember ring (to do) → ring filling with progress → green check (done).
private struct HomeSetupMark: View {
    let state: HomeSetupMarkState
    private let size: CGFloat = 18

    var body: some View {
        ZStack {
            switch state {
            case .todo:
                Circle().strokeBorder(Theme.ember, lineWidth: 1.5)
            case .progress(let fraction):
                Circle().strokeBorder(Theme.emberSoft, lineWidth: 2)
                Circle()
                    .inset(by: 1)
                    .trim(from: 0, to: max(0.06, fraction ?? 0.25))
                    .stroke(Theme.ember, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            case .done:
                Circle().fill(Theme.positive)
                Image(systemName: "checkmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.white)
            case .failed:
                Circle().fill(Theme.danger)
                Image(systemName: "exclamationmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .animation(Theme.Motion.hover, value: state)
        .accessibilityElement()
    }
}

private struct HomeVerticalRule: View {
    var body: some View {
        Rectangle().fill(Theme.hairline).frame(width: 1).accessibilityHidden(true)
    }
}

// MARK: - Stats

private struct HomeDay: Identifiable, Equatable {
    let date: Date
    let words: Int
    var id: Date { date }
}

/// Usage totals and the last 14 days' words, built in one pass over the history.
private struct HomeStats {
    let usage: UsageStats
    let days: [HomeDay]

    static let dayCount = 14

    init(entries: [HistoryEntry], now: Date = Date()) {
        usage = UsageStats(entries: entries)
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let starts = (0..<Self.dayCount).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        var words = [Int](repeating: 0, count: starts.count)
        if let first = starts.first {
            for e in entries where e.date >= first {
                let day = cal.startOfDay(for: e.date)
                if let i = starts.firstIndex(of: day) ?? (day > today ? starts.count - 1 : nil) {
                    words[i] += e.wordCount
                }
            }
        }
        days = zip(starts, words).map { HomeDay(date: $0, words: $1) }
    }

    /// "Time saved" split for a `StatTile`: ("45", "s"), ("12", "min"), ("2 h 5", "min"), ("3", "h").
    static func savedParts(minutes: Double) -> (value: String, unit: String) {
        if minutes < 1 { return ("\(Int((minutes * 60).rounded()))", "s") }
        let m = Int(minutes.rounded())
        if m < 60 { return ("\(m)", "min") }
        return m % 60 == 0 ? ("\(m / 60)", "h") : ("\(m / 60) h \(m % 60)", "min")
    }
}

/// 14 ember bars, one per day (empty days keep their slot as a short stub),
/// with three day labels and a hover readout in the header.
private struct HomeWordsChart: View {
    let days: [HomeDay]
    @State private var hovered: Date?

    private var maxWords: Int { days.map(\.words).max() ?? 0 }
    private var total: Int { days.reduce(0) { $0 + $1.words } }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last 14 days").textStyle(.eyebrow)
                Spacer()
                readout
                    .font(Theme.Font.mono)
                    .foregroundStyle(Theme.ink2)
                    .monospacedDigit()
            }
            chart
                .frame(height: 64)
                .overlay {
                    if total == 0 {
                        Text("Words per day will show here.")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.ink3)
                            .padding(.bottom, 18)
                    }
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Words per day, last 14 days")
        .accessibilityValue(days.map { "\(Format.dayHeader($0.date)): \($0.words)" }.joined(separator: ", "))
    }

    @ViewBuilder private var readout: some View {
        if let hovered, let day = days.first(where: { $0.date == hovered }) {
            Text("\(Format.dayHeader(day.date)) · \(Format.number(day.words)) \(day.words == 1 ? "word" : "words")")
        } else {
            Text("\(Format.number(total)) words")
        }
    }

    private var chart: some View {
        let top = Double(max(maxWords, 1))
        let stub = top * 0.035
        return Chart(days) { day in
            BarMark(x: .value("Day", day.date, unit: .day),
                    yStart: .value("Words", 0),
                    yEnd: .value("Words", day.words > 0 ? max(Double(day.words), stub * 1.5) : stub),
                    width: .ratio(0.62))
                .foregroundStyle(day.words > 0 ? Theme.ember : Theme.hairlineStrong)
                .opacity(hovered == nil || hovered == day.date ? 1 : 0.45)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3, style: .continuous))
        }
        .chartYScale(domain: 0...top)
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: labelDates) { value in
                AxisValueLabel(anchor: .top, collisionResolution: .disabled) {
                    if let date = value.as(Date.self) {
                        Text(axisLabel(date))
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.ink3)
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let frame = proxy.plotFrame else { return }
                            let x = location.x - geo[frame].origin.x
                            if let date: Date = proxy.value(atX: x) {
                                let day = Calendar.current.startOfDay(for: date)
                                hovered = days.contains(where: { $0.date == day }) ? day : nil
                            }
                        case .ended:
                            hovered = nil
                        }
                    }
            }
        }
        .animation(Theme.Motion.hover, value: hovered)
    }

    private var labelDates: [Date] {
        // Noon, so each label centers under its day's bar.
        let picks = days.count == HomeStats.dayCount ? [days[0], days[7], days[13]] : days
        return picks.map { $0.date.addingTimeInterval(12 * 3600) }
    }

    private func axisLabel(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}
