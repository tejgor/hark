import Foundation

/// Pure helpers for "command mode edits the text just pasted": deciding how to
/// get at the pasted text in the focused app, and checking that what the app
/// shows (or copies back) is that text before anything is replaced.
public enum LastPaste {

    /// How the app lets Hark replace the text before the caret.
    public enum Surface: Equatable, Sendable {
        /// A normal text field or editor: select the text, then paste over it.
        case text
        /// A terminal: the shell owns the line, so delete with Backspace, then paste.
        case terminal
        /// Can't tell (an editor that also hosts terminals, without Accessibility
        /// details): leave the text alone.
        case unknown
    }

    /// Terminal apps, where text can't be selected from the keyboard.
    public static let terminalBundleIDs: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty", "com.github.wez.wezterm", "org.alacritty", "io.alacritty", "co.zeit.hyper",
        "com.raphaelamorim.rio", "dev.commandline.waveterm", "com.termius-dmg.mac",
    ]

    /// Editors built on VS Code, which host integrated terminals (xterm.js) in
    /// the same window as the editor.
    public static let editorsWithTerminals: Set<String> = [
        "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92", // Cursor
        "com.exafunction.windsurf", "com.vscodium", "com.trae.app",
    ]

    /// Where the paste went, from the app and what Accessibility says about the
    /// focused element. `domClasses` is Chromium's `AXDOMClassList` (xterm.js
    /// focuses a textarea with class `xterm-helper-textarea`), `labels` the
    /// element's description, title and role description.
    public static func surface(bundleID: String?, domClasses: [String], labels: [String], role: String?) -> Surface {
        if let bundleID, terminalBundleIDs.contains(bundleID) { return .terminal }
        if domClasses.contains(where: { $0.hasPrefix("xterm") }) { return .terminal }
        if let bundleID, editorsWithTerminals.contains(bundleID) {
            if labels.contains(where: { $0.localizedCaseInsensitiveContains("terminal") }) { return .terminal }
            // Only a positively identified text area is the editor; anything
            // else may be a terminal whose details aren't exposed.
            return role == "AXTextArea" || role == "AXTextField" ? .text : .unknown
        }
        return .text
    }

    /// Terminal pastes are deleted blind (one Backspace per character), so
    /// each paste in the block must have gone in as plain characters: TUIs
    /// such as Claude Code collapse a long or multi-line paste into a
    /// placeholder that one Backspace removes whole. `pieces` are the pastes
    /// in order; the total is capped so the Backspaces stay quick.
    public static func terminalCanDelete(_ pieces: [String]) -> Bool {
        !pieces.isEmpty
            && pieces.allSatisfy { !$0.contains(where: \.isNewline) && $0.count <= 500 }
            && pieces.reduce(0) { $0 + $1.count } <= 3000
    }

    /// One step back through Hark's pastes. `states` are the block's contents
    /// after each paste (pieces in order), oldest first; the first is where
    /// undo stops. Returns what to take out (the text before the caret, as
    /// pieces) and what to put back: a dictation was added to the block, so
    /// undo removes just it; a command replaced the block (or a selection), so
    /// undo swaps its result for what was there before.
    public static func undoStep(_ states: [[String]]) -> (remove: [String], insert: [String])? {
        guard states.count > 1 else { return nil }
        let now = states[states.count - 1], before = states[states.count - 2]
        if now.count > before.count, Array(now.prefix(before.count)) == before {
            return (Array(now.dropFirst(before.count)), [])
        }
        return (now, before)
    }

    /// Whether a dictation needs a space in front of it to stand apart from
    /// `before`, the text just before the caret (nil or empty: the start of the
    /// field, or unknown, so nothing is added). No space after whitespace or an
    /// opening bracket or quote, before closing punctuation, or between
    /// Chinese or Japanese characters, which aren't spaced.
    public static func needsLeadingSpace(before: String?, text: String) -> Bool {
        guard let last = before?.last, let first = text.first else { return false }
        if last.isWhitespace || first.isWhitespace { return false }
        if "([{<“‘«¿¡".contains(last) { return false }
        if last == "\"" || last == "'" {
            // A straight quote opens when it follows a space or starts the text.
            let quoteAt = before!.index(before: before!.endIndex)
            guard quoteAt > before!.startIndex else { return false }
            if before![before!.index(before: quoteAt)].isWhitespace { return false }
        }
        if ".,;:!?)]}>”’»%…".contains(first) { return false }
        if unspaced(last) || unspaced(first) { return false }
        return true
    }

    /// Han, kana, and CJK and full-width punctuation.
    private static func unspaced(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x3000...0x30FF).contains(v) || (0x3400...0x4DBF).contains(v)
            || (0x4E00...0x9FFF).contains(v) || (0xFF00...0xFFEF).contains(v)
    }

    /// The UTF-16 range of `pasted` in `value` when it ends exactly at `caret`
    /// (Accessibility ranges are UTF-16), else nil.
    public static func rangeBeforeCaret(value: String, caret: Int, pasted: String) -> NSRange? {
        let v = value as NSString
        let n = (pasted as NSString).length
        guard n > 0, caret >= n, caret <= v.length else { return nil }
        let range = NSRange(location: caret - n, length: n)
        return same(v.substring(with: range), pasted) ? range : nil
    }

    /// Whether the app's copy of the text is the text Hark pasted, allowing for
    /// what apps do to plain text on the way in and out: line endings, smart
    /// quotes and dashes, non-breaking spaces, runs of whitespace, and a
    /// trailing newline added on copy.
    public static func same(_ a: String, _ b: String) -> Bool {
        normalized(a) == normalized(b)
    }

    static func normalized(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        var pendingSpace = false
        for ch in s {
            let c: Character
            switch ch {
            case "\u{2018}", "\u{2019}", "\u{201B}", "\u{2032}": c = "'"
            case "\u{201C}", "\u{201D}", "\u{201F}", "\u{2033}": c = "\""
            case "\u{2013}", "\u{2014}": c = "-"
            default: c = ch
            }
            if c.isWhitespace {
                pendingSpace = true
                continue
            }
            if pendingSpace && !out.isEmpty { out.append(" ") }
            pendingSpace = false
            out.append(c)
        }
        return out
    }
}
