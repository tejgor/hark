import Cocoa
import Combine
import SwiftUI
import HarkCore

// MARK: - Panel

/// The dictation HUD: a dark pill at the bottom of the screen with the mouse,
/// and the live transcript in a caption above it.
///
/// The panel is a transparent canvas (720x180) larger than the pill and the
/// caption, so both can change size and cast their shadows without clipping.
/// It never takes focus or key (the target app keeps its cursor), ignores the
/// mouse and joins every Space and every Stage Manager stage, full-screen
/// apps included. It also stays put when the app is hidden, which an
/// accessory app can be without noticing (Hide Others).
///
/// `show()` springs the pill in; `hide()` plays the reverse and only then
/// orders the panel out. A `show()` during the hide animation cancels the
/// pending order-out and springs back from wherever the pill is.
///
/// Each dictation gets a fresh window: once the pill has faded out, the panel
/// is closed and the next one built (ordered out, so it costs nothing on
/// screen and nothing at key-down). The window server decides which Spaces a
/// window joins when it first appears, and over time can narrow an
/// all-Spaces window to a single Space: with full-screen apps around, the
/// HUD ended up pinned to one full-screen Space and invisible in every other,
/// until it happened to be shown on that Space again. Neither re-showing the
/// window nor re-setting its collection behavior undoes that; a new window
/// joins every Space.
@MainActor
final class HUDController {
    static let canvasSize = NSSize(width: 720, height: 180)
    /// The pill's bottom edge inside the canvas (room below for its shadow).
    static let pillBottomInset: CGFloat = 30
    /// The pill's bottom edge above the screen's visible frame.
    private static let screenInset: CGFloat = 28

    private let controller: DictationController
    private let presentation = HUDPresentation()
    private var panel: NSPanel
    private var pendingOrderOut: DispatchWorkItem?
    private var pendingPresent: DispatchWorkItem?

    init(controller: DictationController) {
        self.controller = controller
        panel = Self.makePanel(controller: controller, presentation: presentation)
    }

    private static func makePanel(controller: DictationController, presentation: HUDPresentation) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: canvasSize),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false // owned here; `close()` only takes it off screen
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false // the pill draws its own
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        // Every Space (full-screen ones included) and, with Stage Manager, every
        // app's stage: it is an overlay for whatever app is being dictated into.
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary]
        // Hiding the app (Hide Others, ⌥⌘H, in any other app hides Hark too)
        // would otherwise take the panel with it, and an accessory app is
        // never activated to bring it back: dictation keeps working with no HUD.
        panel.canHide = false
        // The HUD may read only these two environment objects (it is hosted
        // outside the main window and the snapshot probe injects the same).
        let host = NSHostingView(rootView: HUDHost(presentation: presentation)
            .environmentObject(controller)
            .environmentObject(controller.settingsStore))
        host.sceneBridgingOptions = []
        // The panel's frame is ours (`position()`). By default the hosting view
        // grows the window to fit its content, from the left edge and never
        // back, which left the pill off center after a wide morph.
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    func show() {
        pendingOrderOut?.cancel()
        pendingOrderOut = nil
        guard !panel.isVisible else {
            // Mid-hide (or already up): spring back from the current frame.
            presentation.isPresented = true
            return
        }
        position()
        presentation.isPresented = false
        panel.orderFrontRegardless()
        // Render the hidden state now (a new panel has never drawn).
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        // One pass in the hidden state first, so the spring has somewhere to start.
        pendingPresent?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.pendingPresent = nil
            self?.presentation.isPresented = true
        }
        pendingPresent = work
        DispatchQueue.main.async(execute: work)
    }

    func hide() {
        pendingPresent?.cancel()
        pendingPresent = nil
        presentation.isPresented = false
        guard panel.isVisible else { return }
        pendingOrderOut?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingOrderOut = nil
            if !self.presentation.isPresented { self.replacePanel() }
        }
        pendingOrderOut = work
        DispatchQueue.main.asyncAfter(deadline: .now() + HUDMotion.hideDuration + 0.05, execute: work)
    }

    /// Takes the faded-out panel off screen for good and builds the next one
    /// (see the type's comment for why each dictation gets its own window).
    private func replacePanel() {
        let old = panel
        old.orderOut(nil)
        old.contentView = nil
        old.close()
        panel = Self.makePanel(controller: controller, presentation: presentation)
    }

    /// Bottom-center of the screen with the mouse (usually the one being typed on).
    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        panel.setFrame(NSRect(x: (frame.midX - Self.canvasSize.width / 2).rounded(),
                              y: frame.minY + Self.screenInset - Self.pillBottomInset,
                              width: Self.canvasSize.width, height: Self.canvasSize.height),
                       display: false)
    }
}

/// Whether the pill is on screen; flipped by `HUDController`, read by `HUDView`
/// through the environment (so `HUDView` itself needs no extra environment object).
@MainActor
private final class HUDPresentation: ObservableObject {
    @Published var isPresented = false
}

private struct HUDHost: View {
    @ObservedObject var presentation: HUDPresentation

    var body: some View {
        HUDView().environment(\.hudPresented, presentation.isPresented)
    }
}

private struct HUDPresentedKey: EnvironmentKey {
    /// True by default, so a bare `HUDView()` (snapshots) shows the pill.
    static let defaultValue = true
}

private extension EnvironmentValues {
    var hudPresented: Bool {
        get { self[HUDPresentedKey.self] }
        set { self[HUDPresentedKey.self] = newValue }
    }
}

private enum HUDMotion {
    static let hideDuration = 0.14
    /// In: a spring with a touch of overshoot. Out: a quick ease-in.
    static let appear = Animation.spring(response: 0.34, dampingFraction: 0.76)
    static let disappear = Animation.easeIn(duration: hideDuration)
    /// Content changes inside the pill (width, state glyphs). No overshoot:
    /// a pill that widens past its size and back reads as a wobble.
    static let morph = Animation.smooth(duration: 0.36)
}

// MARK: - View

/// The HUD's content, bottom-centered in its canvas: the pill, and above it
/// the caption with the live transcript.
/// Environment objects: `DictationController` and `SettingsStore` only.
///
/// The pill keeps one width through a dictation, so it never shifts as words
/// arrive: the transcript lives in the caption, which grows upward and evenly
/// about the centre, and "Polishing…" takes the place of the waveform and
/// timer inside the pill's existing width.
///
/// This view observes the controller, so it re-evaluates whenever the mic
/// level is published (~50 times a second). It only derives a small
/// `HUDState` and hands it to `HUDCaption` and `HUDPill`, which are
/// `Equatable` and so are skipped unless what they show really changes. The
/// waveform reads the level through `HUDLevelMeter` instead, on its own
/// display-linked clock.
struct HUDView: View {
    @EnvironmentObject private var controller: DictationController
    @EnvironmentObject private var store: SettingsStore
    @Environment(\.hudPresented) private var presented
    @Environment(\.harkSnapshotMode) private var snapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var meter = HUDLevelMeter()
    @State private var listeningSince: Date?
    /// The last listening/processing state, kept while the pill animates out
    /// (the phase is already idle by then and the content must not change).
    @State private var lastState: HUDState.Mode = .dictate(handsFree: false)
    /// The last listening mode, which the pill keeps laying out while polishing.
    @State private var lastListening: HUDState.Mode = .dictate(handsFree: false)

    private var mode: HUDState.Mode { HUDState.Mode(controller.phase) ?? lastState }

    var body: some View {
        let mode = self.mode
        let state = HUDState(mode: mode,
                             layout: mode.isListening ? mode : lastListening,
                             preview: controller.livePreview.trimmingCharacters(in: .whitespacesAndNewlines),
                             keyLabel: store.settings.triggerKey.keycapLabel,
                             since: listeningSince,
                             editingLastPaste: controller.editingLastPaste)
        VStack(spacing: 0) {
            HUDCaption(state: state)
                .equatable()
            HUDPill(state: state, meter: meter, presented: presented)
                .equatable()
        }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.accessibilityText)
        .scaleEffect(presented || reduceMotion ? 1 : 0.92, anchor: .bottom)
        .offset(y: presented || reduceMotion ? 0 : 8)
        .opacity(presented ? 1 : 0)
        .animation(reduceMotion ? Theme.Motion.reduced : presented ? HUDMotion.appear : HUDMotion.disappear,
                   value: presented)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, HUDController.pillBottomInset)
        .onAppear(perform: setUp)
        .onChange(of: controller.phase) { old, new in phaseChanged(from: old, to: new) }
        .onChange(of: presented) { _, isPresented in
            if isPresented { meter.attach(controller.$level) } else { meter.detach() }
        }
    }

    private func setUp() {
        if let m = HUDState.Mode(controller.phase) {
            lastState = m
            if m.isListening { lastListening = m }
        }
        if snapshot {
            listeningSince = Date().addingTimeInterval(-4.4)
            meter.seedForSnapshot()
            return
        }
        if controller.phase.isListening, listeningSince == nil { listeningSince = Date() }
        if presented { meter.attach(controller.$level) }
    }

    private func phaseChanged(from old: DictationController.Phase, to new: DictationController.Phase) {
        if let m = HUDState.Mode(new) {
            lastState = m
            if m.isListening { lastListening = m }
        }
        // A new dictation: fresh clock, quiet waveform. (The old clock is kept
        // otherwise, so the pill does not flash "0:00" while it fades out.)
        if new.isListening && !old.isListening {
            listeningSince = Date()
            meter.reset()
        }
    }
}

/// Everything the HUD shows, minus the live mic level.
private struct HUDState: Equatable {
    enum Mode: Equatable {
        case dictate(handsFree: Bool)
        case command(handsFree: Bool)
        case processing

        init?(_ phase: DictationController.Phase) {
            switch phase {
            case .listening(let command, let handsFree):
                self = command ? .command(handsFree: handsFree) : .dictate(handsFree: handsFree)
            case .processing: self = .processing
            default: return nil
            }
        }

        var isListening: Bool { self != .processing }
        var isCommand: Bool {
            if case .command = self { return true }
            return false
        }
        var isHandsFree: Bool {
            switch self {
            case .dictate(let h), .command(let h): return h
            case .processing: return false
            }
        }
    }

    var mode: Mode
    /// The listening mode the pill lays out: the current one, or while
    /// polishing the one before it (so the pill keeps its width).
    var layout: Mode
    var preview: String
    var keyLabel: String
    var since: Date?
    /// A command on the text just pasted (nothing was selected).
    var editingLastPaste = false

    var accessibilityText: String {
        var s: String
        switch mode {
        case .dictate(let handsFree): s = handsFree ? "Hark, listening hands-free" : "Hark, listening"
        case .command: s = editingLastPaste ? "Hark, command mode, editing your last dictation" : "Hark, command mode"
        case .processing: s = "Hark, polishing"
        }
        if !preview.isEmpty { s += ": \(preview)" }
        return s
    }
}

/// The pill: state glyph, then the waveform and timer (with the hands-free
/// hint after them), or "Polishing…" in their place. Command mode changes only
/// the glyph (a wand) and warms the edge, so switching to it mid-recording
/// moves nothing.
/// `Equatable` on what it shows (not the transcript), so a new preview
/// does not re-evaluate it.
private struct HUDPill: View, Equatable {
    let state: HUDState
    let meter: HUDLevelMeter
    let presented: Bool

    static func == (a: HUDPill, b: HUDPill) -> Bool {
        a.state.mode == b.state.mode && a.state.layout == b.state.layout
            && a.state.keyLabel == b.state.keyLabel && a.state.since == b.state.since
            && a.presented == b.presented && a.meter === b.meter
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var listening: Bool { state.mode.isListening }

    var body: some View {
        HStack(spacing: 0) {
            HUDGlyph(mode: state.mode, meter: meter, live: presented)
                .frame(width: 18, height: 18)

            // Both layers are always laid out, so the pill is as wide as the
            // listening row and keeps that width while it polishes.
            ZStack(alignment: .leading) {
                listeningRow
                    .opacity(listening ? 1 : 0)
                Text("Polishing…")
                    .font(Theme.Font.ui(12.5, .semibold))
                    .foregroundStyle(Theme.hudText)
                    .fixedSize()
                    .padding(.leading, 7)
                    .opacity(listening ? 0 : 1)
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, 17)
        .frame(height: 44)
        .fixedSize()
        .background(HUDSurface(shape: Capsule()))
        // Command mode warms the edge to ember, so the mode reads at a glance.
        .overlay(
            Capsule()
                .strokeBorder(LinearGradient(colors: [Theme.ember.opacity(0.6), Theme.ember.opacity(0.22)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .opacity(state.layout.isCommand ? 1 : 0)
        )
        .animation(reduceMotion ? Theme.Motion.reduced : HUDMotion.morph, value: [state.mode, state.layout])
    }

    private var listeningRow: some View {
        HStack(spacing: 0) {
            HUDWaveform(meter: meter, running: presented && listening)
                .padding(.leading, 10)
            HUDTimer(since: state.since, running: presented && listening)
                .padding(.leading, 10)
            if state.layout.isHandsFree {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Keycap(state.keyLabel, size: .small)
                    Text("done")
                    Text("·").padding(.horizontal, 1)
                    Keycap("esc", size: .small)
                    Text("cancel")
                }
                .font(Theme.Font.ui(11.5, .medium))
                .foregroundStyle(Theme.hudDim)
                .fixedSize()
                .padding(.leading, 14)
                .transition(.opacity.combined(with: .offset(x: 6)))
            }
        }
    }
}

/// The caption above the pill: the live transcript, centred, at most two
/// lines with the newest words kept (earlier lines scroll off the top). It
/// grows upward and evenly about the centre, so the pill below never moves.
private struct HUDCaption: View, Equatable {
    let state: HUDState

    /// The widest the text gets before it wraps.
    static let textWidth: CGFloat = 440

    static func == (a: HUDCaption, b: HUDCaption) -> Bool {
        a.state.preview == b.state.preview && a.state.mode == b.state.mode
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if !state.preview.isEmpty {
                LastLines(lines: 2) {
                    Text(verbatim: "A").hidden() // one line, for the line height
                    Text(state.preview)
                        .foregroundStyle(state.mode == .processing ? Theme.hudDim : Theme.hudText)
                }
                .font(Theme.Font.serif(14.5))
                .clipped()
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(HUDSurface(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)))
                // Proposes the full width; the bubble hugs its text inside it, centred.
                .frame(width: Self.textWidth + 28)
                .padding(.bottom, 8)
                .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        // A fixed-width slot, bubble or not: when the bubble appeared, the
        // column above the pill changed width and the pill jumped to the
        // canvas's left edge before sliding back.
        .frame(width: Self.textWidth + 28)
        .animation(reduceMotion ? Theme.Motion.reduced : HUDMotion.morph, value: state)
    }
}

/// Wraps text at the proposed width and shows only its last `lines` lines,
/// like a subtitle: longer text overflows upward (the caller clips it), so
/// the newest words stay in view. Subviews: a one-line text in the same font
/// (hidden, it gives the line height), then the text itself.
private struct LastLines: Layout {
    let lines: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let lineHeight = subviews[0].sizeThatFits(.unspecified).height
        let full = subviews[1].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: full.width, height: min(full.height, (lineHeight * CGFloat(lines)).rounded(.up)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        subviews[0].place(at: bounds.origin, proposal: .unspecified)
        let full = subviews[1].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        subviews[1].place(at: CGPoint(x: bounds.midX, y: bounds.maxY), anchor: .bottom,
                          proposal: ProposedViewSize(width: full.width, height: full.height))
    }
}

/// The HUD's dark surface: hudInk over a dark material, a 1px light edge, a soft shadow.
private struct HUDSurface<S: InsettableShape>: View {
    let shape: S

    var body: some View {
        ZStack {
            shape.fill(.ultraThinMaterial)
            shape.fill(Theme.hudInk.opacity(0.92))
            // The 1px edge, a touch brighter at the top so the surface reads as lit from above.
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.15), .white.opacity(0.07)],
                                              startPoint: .top, endPoint: .bottom), lineWidth: 1)
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }
}

// MARK: - Glyph

/// The state glyph at the left of the pill: an ember dot with a halo that
/// breathes with the voice (push-to-talk), a lock (hands-free), a wand
/// (command), or the brand mark with its arc orbiting (processing).
private struct HUDGlyph: View {
    let mode: HUDState.Mode
    let meter: HUDLevelMeter
    let live: Bool

    /// The listening glyphs are always in place, one shown at a time, so a
    /// change of mode (dictation to command, to hands-free) cross-fades them
    /// where they stand instead of inserting views.
    var body: some View {
        let dot = mode == .dictate(handsFree: false)
        let lock = mode == .dictate(handsFree: true)
        let wand = mode.isCommand
        ZStack {
            HUDVoiceDot(meter: meter, live: live && dot)
                .glyphVisible(dot)
            Image(systemName: "lock.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.ember)
                .glyphVisible(lock)
            Image(systemName: "wand.and.sparkles")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.ember)
                .rotationEffect(.degrees(wand ? 0 : -30))
                .glyphVisible(wand)
            if mode == .processing {
                HarkMark(size: 17, state: .processing, arcColor: Theme.hudText)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
    }
}

private extension View {
    func glyphVisible(_ visible: Bool) -> some View {
        scaleEffect(visible ? 1 : 0.4).opacity(visible ? 1 : 0)
    }
}

/// The ember dot. Its halo follows the (smoothed) mic level; with Reduce
/// Motion it is a still, soft ring.
private struct HUDVoiceDot: View {
    let meter: HUDLevelMeter
    let live: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.harkSnapshotMode) private var snapshot

    var body: some View {
        if reduceMotion || snapshot || !live {
            dot(level: reduceMotion ? 0.35 : 0.55)
        } else {
            TimelineView(.animation) { context in
                dot(level: meter.haloLevel(at: context.date.timeIntervalSinceReferenceDate))
            }
        }
    }

    private func dot(level: CGFloat) -> some View {
        ZStack {
            // A soft glow, not a ring: ember fading to nothing at the edge.
            Circle()
                .fill(RadialGradient(colors: [Theme.ember.opacity(0.35 + 0.35 * level), Theme.ember.opacity(0)],
                                     center: .center, startRadius: 3.5, endRadius: 5.5 + 3.5 * level))
                .frame(width: 18, height: 18)
            Circle()
                .fill(Theme.emberGradient)
                .frame(width: 8, height: 8)
        }
        .frame(width: 18, height: 18)
    }
}

// MARK: - Waveform

/// A scrolling history of the mic level, newest at the right. The meter
/// samples at a steady rate; between samples the bars glide left so the
/// motion is continuous, not stepped.
private struct HUDWaveform: View {
    let meter: HUDLevelMeter
    let running: Bool

    static let barWidth: CGFloat = 2.5
    static let gap: CGFloat = 2
    static let maxHeight: CGFloat = 22
    static let minHeight: CGFloat = 3
    static var width: CGFloat {
        CGFloat(HUDLevelMeter.barCount) * (barWidth + gap) - gap
    }

    @Environment(\.harkSnapshotMode) private var snapshot

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !running || snapshot)) { context in
            let now = context.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let progress = running && !snapshot ? meter.advance(to: now) : 0
                let step = Self.barWidth + Self.gap
                let bars = meter.bars
                for (i, value) in bars.enumerated() {
                    // bars[0] is sliding out at the left, the last one sliding in at the right.
                    let x = (CGFloat(i) - progress) * step
                    guard x > -Self.barWidth, x < size.width else { continue }
                    let h = Self.minHeight + (Self.maxHeight - Self.minHeight) * value
                    let rect = CGRect(x: x, y: (size.height - h) / 2, width: Self.barWidth, height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: Self.barWidth / 2),
                             with: .color(.white.opacity(0.9)))
                }
            }
        }
        .frame(width: Self.width, height: Self.maxHeight)
        // Fade the oldest bars out at the left; new ones slide in under a hard right edge.
        .mask(LinearGradient(stops: [.init(color: .black.opacity(0), location: 0),
                                     .init(color: .black, location: 0.12)],
                             startPoint: .leading, endPoint: .trailing))
        .accessibilityHidden(true)
    }
}

/// Mic-level history for the waveform and the voice dot's halo.
///
/// While the pill is up it listens to `controller.$level` (published from the
/// audio tap, ~50 Hz) and keeps only the loudest value since the last sample;
/// the waveform's display clock calls `advance(to:)`, which pushes one bar
/// every `interval`. Nothing here publishes, so the audio rate never reaches
/// SwiftUI. Detached (and so idle) while the pill is hidden.
@MainActor
private final class HUDLevelMeter {
    static let barCount = 26
    /// ~16 bars a second: 26 bars hold about 1.6 s of speech.
    static let interval: TimeInterval = 1.0 / 16

    /// Bar heights 0...1, oldest first; one extra bar slides in at the right.
    private(set) var bars = Array(repeating: CGFloat(0), count: barCount + 1)

    private var subscription: AnyCancellable?
    private var latest: Float = 0
    private var peak: Float = 0
    private var lastTick: TimeInterval = 0
    private var halo: CGFloat = 0
    private var lastHaloTime: TimeInterval = 0

    func attach(_ levels: Published<Float>.Publisher) {
        guard subscription == nil else { return }
        subscription = levels.sink { [weak self] level in
            MainActor.assumeIsolated { self?.receive(level) }
        }
    }

    func detach() {
        subscription = nil
    }

    func reset() {
        bars = Array(repeating: 0, count: Self.barCount + 1)
        latest = 0
        peak = 0
        lastTick = 0
        halo = 0
        lastHaloTime = 0
    }

    private func receive(_ level: Float) {
        latest = level
        peak = max(peak, level)
    }

    /// Pushes the bars due by `now`; returns how far (0..<1) the next one has slid in.
    func advance(to now: TimeInterval) -> CGFloat {
        // First frame, or back after a pause: restart the clock rather than catch up.
        if lastTick == 0 || now - lastTick > 0.5 { lastTick = now }
        while now - lastTick >= Self.interval {
            bars.removeFirst()
            bars.append(Self.curve(peak))
            peak = latest
            lastTick += Self.interval
        }
        return CGFloat((now - lastTick) / Self.interval)
    }

    /// The level for the voice dot's halo: quick to rise, slow to fall.
    func haloLevel(at now: TimeInterval) -> CGFloat {
        let dt = lastHaloTime == 0 ? 0 : min(0.1, now - lastHaloTime)
        lastHaloTime = now
        let target = Self.curve(latest)
        let rate: Double = target > halo ? 18 : 5
        halo += (target - halo) * CGFloat(1 - exp(-rate * dt))
        return halo
    }

    /// Perceptual curve. The recorder maps -50...0 dB to 0...1, so room noise
    /// sits under ~0.12 (a quiet baseline of minimum-height bars) and normal
    /// speech at ~0.4-0.7, which lands at roughly 40-80% of the height.
    static func curve(_ level: Float) -> CGFloat {
        let x = max(0, min(1, (CGFloat(level) - 0.12) / 0.73))
        return pow(x, 0.85)
    }

    /// A speech-shaped history for still frames (`harkSnapshotMode`): a little
    /// silence, then syllables with dips between words.
    func seedForSnapshot() {
        let shape: [CGFloat] = [0, 0, 0.02, 0.06, 0.32, 0.58, 0.74, 0.52, 0.30, 0.46, 0.70, 0.82, 0.64,
                                0.38, 0.16, 0.28, 0.56, 0.72, 0.60, 0.42, 0.62, 0.78, 0.54, 0.34, 0.48, 0.66, 0.5]
        bars = Array(shape.prefix(Self.barCount + 1))
        latest = 0.62
        halo = 0.55
    }
}

// MARK: - Timer

/// Elapsed listening time, "0:04".
private struct HUDTimer: View {
    let since: Date?
    let running: Bool

    var body: some View {
        Group {
            if let since, running {
                TimelineView(.periodic(from: since, by: 1)) { context in
                    label(context.date.timeIntervalSince(since))
                }
            } else {
                label(since.map { Date().timeIntervalSince($0) } ?? 0)
            }
        }
        .accessibilityHidden(true)
    }

    private func label(_ seconds: TimeInterval) -> some View {
        Text(Format.clock(seconds))
            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
            .foregroundStyle(Theme.hudDim)
            .fixedSize()
    }
}
