import Cocoa
import ApplicationServices
import HarkCore

/// Remembers what Hark pasted and where, so a command right after one or more
/// dictations can edit all of them without the user selecting anything, and
/// ⌥⌘Z can take Hark's pastes back one at a time.
///
/// Consecutive pastes form one block while nothing the user did could have
/// moved the caret: no key typed and no click (the hotkey tap reports both,
/// Hark's own keys, the Esc it swallows and ⌥⌘Z excluded), still the same app
/// and focused element. Each paste lands at the end of the one before, so the
/// block is one stretch of text ending at the caret, with nothing selected.
@MainActor
final class PasteTracker {
    struct Paste {
        /// The whole block: every paste in it, in order.
        let text: String
        /// The pastes that make up the block, in order.
        let pieces: [String]
        let pid: pid_t
        let bundleID: String?
        /// The focused element when the paste landed (nil if Accessibility
        /// couldn't say, as in an Electron app with it off).
        let element: AXUIElement?
        let date: Date
    }

    /// The current block (nil when there is none, or it's no longer fresh).
    private(set) var last: Paste?
    /// The block after each of Hark's pastes, oldest first, for undo
    /// (`LastPaste.undoStep`). The first entry is where undo stops: empty, or
    /// the user's own text a command replaced.
    private var states: [[String]] = []
    /// A backstop; typing or clicking ends a paste's freshness long before.
    private let maxAge: TimeInterval = 600

    /// Whether there may be something to undo (cheap: no Accessibility call,
    /// so the hotkey tap can decide on the spot whether to keep ⌥⌘Z).
    var mayUndo: Bool { last != nil && states.count > 1 }

    /// A dictation was pasted, with `spacer` (a space or nothing) in front of
    /// it: it joins the block it followed, if that is still fresh, spacer and
    /// all. A new block leaves the spacer out, so a command on it or an undo
    /// keeps the space that separates it from the text before.
    func recordDictation(_ text: String, spacer: String, target: TextInserter.Target) {
        if let block = fresh(for: target) {
            states.append(block.pieces + [spacer + text])
        } else {
            states = [[], [text]]
        }
        update(target)
    }

    /// A command's result was pasted over the block (`editedBlock`), over a
    /// selection (`replaced`), or at the caret. It starts a new block; undo
    /// puts back what it replaced.
    func recordCommand(_ result: String, replaced: String?, editedBlock: Bool, target: TextInserter.Target) {
        if editedBlock, fresh(for: target) != nil {
            states.append([result])
        } else {
            states = [replaced.map { [$0] } ?? [], [result]]
        }
        update(target)
    }

    /// What one undo would take out and put back, if the block is still fresh.
    func undoStep(for target: TextInserter.Target) -> (remove: [String], insert: [String])? {
        guard fresh(for: target) != nil else { return nil }
        return LastPaste.undoStep(states)
    }

    /// An undo went through: the block is what it was before that paste.
    func didUndo(target: TextInserter.Target) {
        guard states.count > 1 else { return }
        states.removeLast()
        update(target)
    }

    func invalidate() {
        last = nil
        states = []
    }

    /// The last paste, if the caret must still be at its end in `target`.
    func fresh(for target: TextInserter.Target) -> Paste? {
        guard let paste = last, paste.pid == target.pid, Date().timeIntervalSince(paste.date) < maxAge else { return nil }
        if let then = paste.element, let now = AX.focusedElement(), !CFEqual(then, now) { return nil }
        return paste
    }

    private func update(_ target: TextInserter.Target) {
        guard let pid = target.pid, let pieces = states.last, !pieces.isEmpty else { last = nil; return }
        last = Paste(text: pieces.joined(), pieces: pieces, pid: pid, bundleID: target.bundleID,
                     element: AX.focusedElement(), date: Date())
    }
}

/// Selects (or, in a terminal, deletes) the text just pasted so the command's
/// result replaces it. Every route checks the app really holds that text
/// before anything is replaced; when it can't, the text is left alone.
@MainActor
enum LastPasteEditor {
    enum Prepared {
        /// Selected through Accessibility; `caret` is where the caret was.
        case selectedAX(element: AXUIElement, caret: Int)
        /// Selected with Shift+← and checked by copying it.
        case selectedKeys
        /// A terminal: delete this many characters with Backspace, then paste.
        case terminal(count: Int)
        /// The text couldn't be found or checked; it was left as it was.
        case failed(Failure)

        var tier: String {
            switch self {
            case .selectedAX: return "ax"
            case .selectedKeys: return "keys"
            case .terminal: return "terminal"
            case .failed(let failure): return "failed: \(failure.rawValue)"
            }
        }
    }

    /// Why the pasted text couldn't be used. The raw value goes to the log.
    enum Failure: String {
        case terminalPaste = "long or multi-line paste in a terminal"
        case unknownSurface = "can't tell editor from terminal"
        case nothingCopied = "couldn't copy the selection"
        case mismatch = "selection didn't match the paste"

        /// For a command on the block.
        var editMessage: String {
            self == .terminalPaste ? "Can't edit that here: in a terminal, only single-line dictations can be edited."
                : "Couldn't find what you dictated. Select it and try again."
        }

        /// For ⌥⌘Z.
        var undoMessage: String {
            self == .terminalPaste ? "Can't undo that here: in a terminal, only single-line dictations can be undone."
                : "Couldn't find what Hark pasted, so nothing was undone."
        }
    }

    /// Runs at key-down, while the user speaks. In apps that can select, the
    /// pasted text lights up, which also shows what the command will edit.
    static func prepare(_ paste: PasteTracker.Paste) async -> Prepared {
        await prepare(paste.pieces, bundleID: paste.bundleID)
    }

    /// Selects `pieces` (pasted in that order, ending at the caret).
    static func prepare(_ pieces: [String], bundleID: String?) async -> Prepared {
        let text = pieces.joined()
        let element = AX.focusedElement()
        let surface = LastPaste.surface(bundleID: bundleID,
                                        domClasses: element.map(AX.domClasses) ?? [],
                                        labels: element.map(AX.labels) ?? [],
                                        role: element.flatMap { AX.string($0, kAXRoleAttribute) })
        switch surface {
        case .terminal:
            return LastPaste.terminalCanDelete(pieces) ? .terminal(count: text.count)
                : .failed(.terminalPaste)
        case .unknown:
            return .failed(.unknownSurface)
        case .text:
            if let element, let selected = selectWithAccessibility(element, text) { return selected }
            return await selectWithKeys(text)
        }
    }

    /// Exact: reads the text before the caret, then sets the selection.
    private static func selectWithAccessibility(_ element: AXUIElement, _ pasted: String) -> Prepared? {
        guard let value = AX.string(element, kAXValueAttribute),
              let caret = AX.range(element, kAXSelectedTextRangeAttribute), caret.length == 0,
              let range = LastPaste.rangeBeforeCaret(value: value, caret: caret.location, pasted: pasted),
              AX.setRange(element, kAXSelectedTextRangeAttribute, CFRange(location: range.location, length: range.length))
        else { return nil }
        // Some apps accept the call and do nothing; check it took.
        guard let now = AX.range(element, kAXSelectedTextRangeAttribute),
              now.location == range.location, now.length == range.length else {
            _ = AX.setRange(element, kAXSelectedTextRangeAttribute, CFRange(location: caret.location, length: 0))
            return nil
        }
        return .selectedAX(element: element, caret: caret.location)
    }

    /// Anywhere with a text cursor: Shift+← once per character, then copy the
    /// selection to check it is exactly the paste (an app that reformatted the
    /// paste, or auto-indented it, fails here and is left alone).
    private static func selectWithKeys(_ pasted: String) async -> Prepared {
        await TextInserter.repeatKey(123, flags: .maskShift, count: pasted.count) // Shift+←
        try? await Task.sleep(nanoseconds: 40_000_000)
        guard let copied = await TextInserter.copySelection() else {
            // Nothing copied: whether anything is selected is unknown, so no
            // arrow key to undo it (it could move the caret instead).
            return .failed(.nothingCopied)
        }
        guard LastPaste.same(copied, pasted) else {
            TextInserter.sendKey(124) // → collapses the selection back to the caret
            return .failed(.mismatch)
        }
        return .selectedKeys
    }

    /// Puts the caret back where it was (cancelled, or the command failed).
    static func restore(_ prepared: Prepared) {
        switch prepared {
        case .selectedAX(let element, let caret):
            _ = AX.setRange(element, kAXSelectedTextRangeAttribute, CFRange(location: caret, length: 0))
        case .selectedKeys:
            TextInserter.sendKey(124)
        case .terminal, .failed:
            break
        }
    }

    /// Replaces the prepared text with `text`.
    static func apply(_ prepared: Prepared, text: String, restoreClipboard: Bool) async {
        await apply(prepared, pieces: [text], restoreClipboard: restoreClipboard)
    }

    /// Replaces the prepared text with `pieces`, or deletes it when there are
    /// none (undo). In a terminal the pieces go in one paste each, as they
    /// first did, so each stays short enough to be taken back out later.
    static func apply(_ prepared: Prepared, pieces: [String], restoreClipboard: Bool) async {
        switch prepared {
        case .terminal(let count):
            await TextInserter.repeatKey(51, count: count) // Backspace
            guard !pieces.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 40_000_000)
            await TextInserter.insertSequence(pieces, restoreClipboard: restoreClipboard)
        case .selectedAX, .selectedKeys:
            if pieces.isEmpty {
                TextInserter.sendKey(51) // Backspace deletes the selection
            } else {
                TextInserter.insert(pieces.joined(), restoreClipboard: restoreClipboard)
            }
        case .failed:
            break
        }
    }
}

/// Thin Accessibility helpers.
@MainActor
enum AX {
    static func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    static func range(_ element: AXUIElement, _ attribute: String) -> CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        return AXValueGetValue(value as! AXValue, .cfRange, &range) ? range : nil
    }

    static func setRange(_ element: AXUIElement, _ attribute: String, _ range: CFRange) -> Bool {
        var r = range
        guard let value = AXValueCreate(.cfRange, &r) else { return false }
        return AXUIElementSetAttributeValue(element, attribute as CFString, value) == .success
    }

    /// Up to `length` characters just before the caret (or the selection) in
    /// the focused element; "" at the start of the field, nil when
    /// Accessibility can't say. Not tied to the main thread, so it can run
    /// while the speech model works; each call gives up after 250 ms.
    nonisolated static func textBeforeCaret(length: Int = 2) -> String? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.25)

        var rangeValue: CFTypeRef?
        var caret = CFRange()
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID(),
              AXValueGetValue(rangeValue as! AXValue, .cfRange, &caret), caret.location >= 0 else { return nil }
        if caret.location == 0 { return "" }
        let start = max(0, caret.location - length)

        // Just those characters, where the app supports it; else the whole value.
        var want = CFRange(location: start, length: caret.location - start)
        if let param = AXValueCreate(.cfRange, &want) {
            var piece: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString,
                                                          param, &piece) == .success,
               let s = piece as? String, !s.isEmpty { return s }
        }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
              let s = value as? NSString, caret.location <= s.length else { return nil }
        return s.substring(with: NSRange(location: start, length: caret.location - start))
    }

    /// Chromium's list of the element's HTML classes.
    static func domClasses(_ element: AXUIElement) -> [String] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXDOMClassList" as CFString, &value) == .success else { return [] }
        return value as? [String] ?? []
    }

    static func labels(_ element: AXUIElement) -> [String] {
        [kAXDescriptionAttribute, kAXTitleAttribute, kAXRoleDescriptionAttribute, kAXHelpAttribute]
            .compactMap { string(element, $0) }
    }

    private static var manualAccessibilityPIDs = Set<pid_t>()

    /// Electron apps build their Accessibility tree only when asked. Without
    /// it Hark can't read their text fields or tell the editor from the
    /// terminal in VS Code-style editors. Asked once per process, at the first
    /// dictation into it, so the tree is ready by the next command.
    static func enableElectronAccessibility(pid: pid_t?) {
        guard let pid, !manualAccessibilityPIDs.contains(pid),
              let url = NSRunningApplication(processIdentifier: pid)?.bundleURL else { return }
        manualAccessibilityPIDs.insert(pid)
        let electron = url.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
        guard FileManager.default.fileExists(atPath: electron.path) else { return }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }
}
