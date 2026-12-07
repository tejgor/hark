import Foundation

/// Deterministic, sub-millisecond cleanup that runs on every dictation.
/// The LLM pass (when enabled) runs on top of this, so the model gets a
/// cleaner input and has less to do.
public enum RuleCleaner {

    // MARK: - Pipeline stages

    /// Before the LLM: voice commands, fillers, "scratch that", stutters, tidy.
    /// `resolvingCorrections` (Full cleanup only) also settles the
    /// self-corrections that need no judgement, see `SelfCorrections`. It runs
    /// before "scratch that" so that "Actually, scratch that, let's use SQLite"
    /// is read as one correction.
    public static func preprocess(_ raw: String, resolvingCorrections: Bool = false) -> String {
        var s = raw
        s = applyVoiceCommands(s)
        s = removeFillers(s)
        if resolvingCorrections { s = SelfCorrections.resolve(s) }
        s = applyScratchThat(s)
        s = removeStutters(s)
        s = tidy(s)
        return s
    }

    /// After the LLM (or straight after preprocess): dictionary, snippets, tone.
    public static func postprocess(_ text: String, dictionary: [DictionaryEntry], snippets: [Snippet], tone: Tone) -> String {
        var s = text
        s = applyDictionary(s, dictionary)
        s = applySnippets(s, snippets)
        s = applyTone(s, tone)
        return s
    }

    // MARK: - Voice commands

    /// "new line" / "new paragraph" -> line breaks. Phonon-2 tends to punctuate
    /// around them ("Hi Sam. New paragraph. Thanks"), so swallow that too.
    public static func applyVoiceCommands(_ s: String) -> String {
        var out = s
        out = replace(out, #",?\s*\bnew paragraph\b[,.;:]?\s*"#, with: "\n\n")
        out = replace(out, #",?\s*\bnew line\b[,.;:]?\s*"#, with: "\n")
        return out
    }

    // MARK: - Fillers

    // Deliberately conservative: "like", "you know", "I mean" are left to the LLM,
    // because rules cannot tell filler use from real use. "er" and "mm" are
    // skipped because they collide with "ER" and "5 mm".
    static let fillerPattern = #"(?<![\w'-])(?:u+m+|u+h+m*|e+r+m+|h+m+)(?![\w'-])[,.…]*\s*"#

    public static func removeFillers(_ s: String) -> String {
        replace(s, fillerPattern, with: "")
    }

    // MARK: - "scratch that"

    /// Drops the sentence (or clause) spoken just before "scratch that".
    public static func applyScratchThat(_ s: String) -> String {
        let marker = try! NSRegularExpression(pattern: #"[,.;]?\s*\b(?:scratch that|delete that|strike that)\b[,.;!]?\s*"#, options: [.caseInsensitive])
        var text = s
        while let m = marker.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range, in: text) {
            let before = String(text[..<r.lowerBound])
            let after = String(text[r.upperBound...])
            // Find the start of the sentence we are cancelling.
            var cut = before.startIndex
            if let idx = before.lastIndex(where: { ".!?\n".contains($0) }) {
                cut = before.index(after: idx)
            }
            let kept = String(before[..<cut])
            text = kept + (kept.isEmpty || kept.hasSuffix("\n") ? "" : " ") + after
        }
        return text
    }

    // MARK: - Stutters

    /// Words that are legitimately doubled in English.
    static let allowedDoubles: Set<String> = ["had", "that", "is", "do", "very", "really", "so", "no", "bye", "ha", "knock", "yeah", "well", "go"]

    /// "the the" -> "the", "I I I think" -> "I think".
    public static func removeStutters(_ s: String) -> String {
        let re = try! NSRegularExpression(pattern: #"\b(\w+)(?:,?\s+\1\b)+"#, options: [.caseInsensitive])
        let ns = s as NSString
        var result = ""
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let word = ns.substring(with: m.range(at: 1))
            if allowedDoubles.contains(word.lowercased()) || word.allSatisfy(\.isNumber) { continue }
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            result += word
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    // MARK: - Tidy

    public static func tidy(_ s: String) -> String {
        var out = s
        out = replace(out, #"[ \t]+"#, with: " ")
        out = replace(out, #" +([,.;:!?])"#, with: "$1")            // "word ," -> "word,"
        out = replace(out, #"([,;:])(?:\s*[,;:])+"#, with: "$1")      // ",," -> ","
        out = replace(out, #",\s*([.!?])"#, with: "$1")               // ", ." -> "."
        out = replace(out, #"([.!?])[.,]+"#, with: "$1")              // ".," -> "."
        out = replace(out, #" *\n *"#, with: "\n")
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:").union(.whitespaces))
        // Leading punctuation left over from a removed filler.
        while let f = out.first, ",.;:".contains(f) { out.removeFirst(); out = out.trimmingCharacters(in: .whitespaces) }
        out = capitalizeSentences(out)
        return out
    }

    /// Capitalizes the first letter and the first letter after ". ", "! ", "? "
    /// or a line break. "google.com" and "3.5" are left alone.
    public static func capitalizeSentences(_ s: String) -> String {
        var chars = Array(s)
        var capNext = true
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if capNext, c.isLetter {
                chars[i] = Character(c.uppercased())
                capNext = false
            } else if c == "\n" {
                capNext = true
            } else if ".!?".contains(c) {
                let next = i + 1 < chars.count ? chars[i + 1] : " "
                capNext = next.isWhitespace
            } else if !c.isWhitespace && !"\"'(“‘".contains(c) {
                capNext = false
            }
            i += 1
        }
        return String(chars)
    }

    // MARK: - Dictionary

    public static func applyDictionary(_ s: String, _ entries: [DictionaryEntry]) -> String {
        var out = s
        for e in entries where !e.written.isEmpty {
            for spoken in e.spoken where !spoken.isEmpty {
                out = replaceWholePhrase(out, phrase: spoken, with: e.written)
            }
            // Fix casing of the written form itself ("github" -> "GitHub").
            out = replaceWholePhrase(out, phrase: e.written, with: e.written)
        }
        return out
    }

    // MARK: - Snippets

    public static func applySnippets(_ s: String, _ snippets: [Snippet]) -> String {
        guard !snippets.isEmpty else { return s }
        // A whole utterance that is just the trigger ("My calendar link.") becomes exactly the expansion.
        let norm = normalized(s)
        if let hit = snippets.first(where: { normalized($0.trigger) == norm && !norm.isEmpty }) {
            return hit.expansion
        }
        var out = s
        for snip in snippets where !snip.trigger.isEmpty {
            out = replaceWholePhrase(out, phrase: snip.trigger, with: snip.expansion)
        }
        return out
    }

    // MARK: - Tone

    public static func applyTone(_ s: String, _ tone: Tone) -> String {
        switch tone {
        case .veryCasual:
            var out = s
            if out.hasSuffix(".") && !out.hasSuffix("..") { out.removeLast() }
            // lowercase the first letter unless it starts with "I " / "I'" or an acronym.
            if let first = out.first, first.isUppercase {
                let second = out.dropFirst().first
                let isAcronym = second.map { $0.isUppercase } ?? false
                let isI = first == "I" && (second == nil || second == " " || second == "'" || second == "’")
                if !isAcronym && !isI { out = first.lowercased() + out.dropFirst() }
            }
            return out
        case .code:
            var out = s
            let sentences = out.filter { ".!?".contains($0) }.count
            if sentences <= 1, out.hasSuffix(".") { out.removeLast() }
            return out
        default:
            return s
        }
    }

    // MARK: - Helpers

    static func replace(_ s: String, _ pattern: String, with template: String, options: NSRegularExpression.Options = [.caseInsensitive]) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return s }
        return re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    /// Case-insensitive whole-word phrase replacement where the phrase may span
    /// flexible whitespace/hyphens ("cooper netties" also matches "Cooper-netties").
    static func replaceWholePhrase(_ s: String, phrase: String, with replacement: String) -> String {
        let words = phrase.split(whereSeparator: { $0 == " " || $0 == "-" }).map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard !words.isEmpty else { return s }
        let pattern = #"(?<![\w])"# + words.joined(separator: #"[\s-]+"#) + #"(?![\w])"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return s }
        let template = NSRegularExpression.escapedTemplate(for: replacement)
        return re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    static func normalized(_ s: String) -> String {
        s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    public static func wordCount(_ s: String) -> Int {
        s.split(whereSeparator: { $0.isWhitespace }).count
    }
}
