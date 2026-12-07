import Foundation

/// Resolves the self-corrections that need no judgement, before the model sees
/// the text: "at nine, I mean ten" -> "at ten", "to accounting, no wait, to
/// finance" -> "to finance".
///
/// A 1-2B model applies only about three in four of these, and sometimes keeps
/// the mistake instead, so the ones with an unmistakable shape are done here,
/// deterministically. A rule fires only when the words after the correction
/// phrase line up with words before it (same kind of word, a repeated opening
/// word, the same last word). "I actually think", "I mean, it's fine" and
/// "no wait, did I tell you" line up with nothing and are left alone, for the
/// model to judge. Tuned against real dictations: see the tests for both sides.
public enum SelfCorrections {

    public static func resolve(_ text: String) -> String {
        text.components(separatedBy: "\n").map(resolveLine).joined(separator: "\n")
    }

    private static func resolveLine(_ line: String) -> String {
        var tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        var changed = false
        // Each pass resolves one correction; a dictation rarely has more than two.
        for _ in 0..<5 {
            guard let next = resolveOnce(tokens) else { break }
            tokens = next
            changed = true
        }
        return changed ? tokens.joined(separator: " ") : line
    }

    // MARK: - Vocabulary

    private enum Kind { case weekday, relativeDay, month, number, ordinal }

    private static let weekdays: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    private static let relativeDays: Set<String> = ["today", "tomorrow", "yesterday", "tonight"]
    private static let months: Set<String> = ["january", "february", "march", "april", "may", "june", "july", "august",
                                              "september", "october", "november", "december"]
    private static let numbers: Set<String> = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                                               "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
                                               "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy",
                                               "eighty", "ninety", "hundred", "thousand"]
    private static let ordinals: Set<String> = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth",
                                                "tenth", "eleventh", "twelfth", "twentieth", "thirtieth"]
    private static let functionWords: Set<String> = ["the", "a", "an", "to", "at", "on", "in", "into", "for", "of", "by", "with", "from",
                                                     "i", "it", "we", "you", "he", "she", "they", "this", "that", "my", "our", "your",
                                                     "and", "or", "is", "are", "was"]
    private static let prepositions: Set<String> = ["on", "in", "at", "to", "into", "for", "by", "with", "from", "under", "over", "near"]
    private static let pronouns: Set<String> = ["it", "he", "she", "they", "we", "i", "that", "this"]
    private static let articles: Set<String> = ["a", "an", "the"]
    /// Words that carry a sentence on after a corrected day or number, rather than starting a new thought.
    private static let continuations: Set<String> = ["at", "on", "in", "for", "by", "to", "with", "from", "so", "because", "if",
                                                     "when", "before", "after", "until", "and", "then"]

    /// Phrases that can only be a correction.
    private static let unambiguous: [[String]] = [["sorry", "i", "meant"], ["no", "wait"], ["wait", "no"], ["scratch", "that"],
                                                  ["scrap", "that"], ["actually", "no"], ["no", "actually"]]
    /// Corrections that are also ordinary words ("make that bigger"): only after punctuation.
    private static let ambiguous: [[String]] = [["let", "me", "rephrase"], ["make", "that"], ["or", "rather"], ["i", "meant"]]
    /// Usually not a correction at all.
    private static let weak: [[String]] = [["i", "mean"], ["actually"]]
    /// Words that attach to a correction phrase next to them ("no no, scrap that", "sorry, I meant").
    private static let connectives: Set<String> = ["no", "sorry", "wait", "oh"]
    /// A correction only straight after another correction phrase ("actually, make it sixty"). On its
    /// own it is an ordinary request ("if the list is long, make it scrollable").
    private static let attached: [String] = ["make", "it"]

    private static func kind(_ core: String) -> Kind? {
        if weekdays.contains(core) { return .weekday }
        if relativeDays.contains(core) { return .relativeDay }
        if months.contains(core) { return .month }
        if numbers.contains(core) || core.range(of: #"^\$?\d[\d,.:]*(am|pm|%)?$"#, options: .regularExpression) != nil { return .number }
        if ordinals.contains(core) || core.range(of: #"^\d+(st|nd|rd|th)$"#, options: .regularExpression) != nil { return .ordinal }
        return nil
    }

    // MARK: - Tokens

    private static func isWordCharacter(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" || c == "'" }

    /// The word inside a token, lowercased, without surrounding punctuation ("Tuesday," -> "tuesday").
    private static func core(_ token: String) -> String {
        var s = Substring(token.replacingOccurrences(of: "’", with: "'"))
        while let f = s.first, !(isWordCharacter(f) || f == "$") { s.removeFirst() }
        while let l = s.last, !(isWordCharacter(l) || l == "%") { s.removeLast() }
        return s.lowercased()
    }

    /// The punctuation closing a token ("Tuesday," -> ",").
    private static func trail(_ token: String) -> String {
        var end = token.endIndex
        while end > token.startIndex {
            let c = token[token.index(before: end)]
            if isWordCharacter(c) || c == "%" { break }
            end = token.index(before: end)
        }
        return String(token[end...])
    }

    private static func withoutTrail(_ token: String) -> String { String(token.dropLast(trail(token).count)) }
    private static func endsSentence(_ token: String) -> Bool { trail(token).last.map { ".?!".contains($0) } ?? false }
    private static func endsClause(_ token: String) -> Bool { trail(token).last.map { ",.;?!".contains($0) } ?? false }
    private static func startsUppercase(_ token: String) -> Bool { token.first?.isUppercase ?? false }

    // MARK: - Correction phrases

    private struct Span {
        var range: Range<Int>
        /// Holds a phrase that can only be a correction, or more than one phrase.
        var certain: Bool
        /// Anything more than a lone "I mean" or "actually".
        var strong: Bool
        var hasUnambiguous: Bool
    }

    private enum Strength { case unambiguous, ambiguous, weak, connective }

    private static func phrase(at i: Int, in cores: [String]) -> (Strength, Int)? {
        for (strength, list) in [(Strength.unambiguous, unambiguous), (.ambiguous, ambiguous), (.weak, weak)] {
            for p in list where i + p.count <= cores.count && Array(cores[i..<(i + p.count)]) == p {
                return (strength, p.count)
            }
        }
        return nil
    }

    /// The next correction phrase at or after `start`, grown over the phrases and
    /// connectives stacked around it ("No no, scrap that", "Actually I mean").
    private static func nextSpan(in cores: [String], from start: Int) -> Span? {
        var i = start
        while i < cores.count {
            guard let (first, length) = phrase(at: i, in: cores) else { i += 1; continue }
            var lower = i, upper = i + length
            var parts = [first]
            while lower > 0, connectives.contains(cores[lower - 1]) { lower -= 1; parts.append(.connective) }
            while upper < cores.count {
                if let (more, n) = phrase(at: upper, in: cores) { upper += n; parts.append(more) }
                else if connectives.contains(cores[upper]) { upper += 1; parts.append(.connective) }
                else if upper + attached.count <= cores.count, Array(cores[upper..<(upper + attached.count)]) == attached {
                    upper += attached.count; parts.append(.ambiguous)
                }
                else { break }
            }
            let hasUnambiguous = parts.contains(.unambiguous)
            return Span(range: lower..<upper,
                        certain: hasUnambiguous || parts.count >= 2,
                        strong: hasUnambiguous || parts.contains(.ambiguous) || parts.count >= 2,
                        hasUnambiguous: hasUnambiguous)
        }
        return nil
    }

    // MARK: - Rules

    /// Applies the first correction that a rule can resolve; nil when none can.
    private static func resolveOnce(_ tokens: [String]) -> [String]? {
        let cores = tokens.map(core)
        let count = tokens.count
        var position = 0
        while let span = nextSpan(in: cores, from: position) {
            position = span.range.upperBound
            let s = span.range.lowerBound, e = span.range.upperBound
            // Needs something before it to correct and something after to correct it with.
            guard s > 0, e < count else { continue }
            // "I actually think", "can we make that bigger": no pause before it, not a correction.
            if !span.certain && trail(tokens[s - 1]).isEmpty { continue }

            // What may be corrected: the sentence the phrase sits in, or the one before if the phrase opens a sentence.
            var sentenceStart = s - 1
            while sentenceStart > 0, !endsSentence(tokens[sentenceStart - 1]) { sentenceStart -= 1 }
            let before = sentenceStart..<s

            // The replacement: what follows, up to the next pause.
            var replacementEnd: Int?
            for k in e..<min(count, e + 8) where endsClause(tokens[k]) { replacementEnd = k + 1; break }
            if replacementEnd == nil, count - e <= 8 { replacementEnd = count }
            let first = cores[e]

            func rebuilt(keeping keep: Int, _ middle: [String], resumingAt resume: Int) -> [String] {
                Array(tokens[..<keep]) + middle + Array(tokens[resume...])
            }
            /// "..., sorry." straight after the replacement goes too, leaving its full stop.
            func skippingSorry(_ resume: Int) -> (Int, String?) {
                if resume < count, cores[resume] == "sorry", resume == count - 1 || endsSentence(tokens[resume]) {
                    return (resume + 1, trail(tokens[resume]))
                }
                return (resume, nil)
            }

            // Same kind of word: "at nine, I mean ten", "twelve chairs, make that fifteen chairs",
            // "two more servers, make that three".
            if let k = kind(first), let a = before.suffix(8).last(where: { kind(cores[$0]) == k }) {
                let tailBefore = Array(cores[(a + 1)..<s])
                var consumed: Int?
                if let end = replacementEnd {
                    let tailAfter = Array(cores[(e + 1)..<end])
                    if tailAfter.isEmpty || tailAfter == tailBefore { consumed = end }
                    // "Tuesday, no wait, Wednesday at three": the one word is the replacement and the
                    // sentence carries on. "Tuesday, no wait, Wednesday is a holiday" is a new thought.
                    else if span.strong, tailBefore.isEmpty, continuations.contains(tailAfter[0]) { consumed = e + 1 }
                } else if span.strong, tailBefore.isEmpty, e + 1 < count, continuations.contains(cores[e + 1]) {
                    consumed = e + 1
                } else if !tailBefore.isEmpty, e + 1 + tailBefore.count <= count,
                          Array(cores[(e + 1)..<(e + 1 + tailBefore.count)]) == tailBefore {
                    consumed = e + 1 + tailBefore.count
                }
                if let consumed {
                    var word = withoutTrail(tokens[e])
                    if k != .weekday, k != .month, tokens[a].first?.isLowercase == true {
                        word = word.prefix(1).lowercased() + word.dropFirst()
                    }
                    var closing = trail(tokens[consumed - 1])
                    let (resume, sorryClosing) = skippingSorry(consumed)
                    if let sorryClosing { closing = sorryClosing }
                    var middle = [word] + tokens[(a + 1)..<s]
                    middle[middle.count - 1] = withoutTrail(middle[middle.count - 1]) + closing
                    return rebuilt(keeping: a, middle, resumingAt: resume)
                }
            }

            // A name for a name: "Send it to John, I mean Jane".
            if let end = replacementEnd, end - e == 1, first != "i",
               startsUppercase(tokens[e]), startsUppercase(tokens[s - 1]), s - 1 > sentenceStart, kind(cores[s - 1]) == nil,
               !((sentenceStart + 1)..<(s - 1)).contains(where: { startsUppercase(tokens[$0]) && cores[$0] != "i" }) {
                let (resume, sorryClosing) = skippingSorry(end)
                let name = sorryClosing.map { withoutTrail(tokens[e]) + $0 } ?? tokens[e]
                return rebuilt(keeping: s - 1, [name], resumingAt: resume)
            }

            // A restart: the replacement opens with a word from before the phrase, and what was said
            // from that word on is what it replaces. "to accounting, no wait, to finance".
            func anchor(_ offset: Int) -> Int? {
                guard e + offset < count else { return nil }
                let word = cores[e + offset]
                return before.suffix(12).last { cores[$0] == word || (articles.contains(cores[$0]) && articles.contains(word)) }
            }
            if let k = anchor(0) {
                let twoWords = e + 1 < count && k + 1 < s && cores[k + 1] == cores[e + 1]
                let sameShape = replacementEnd.map { s - k == $0 - e } ?? false
                // Without the same shape, a repeated word is only a restart if it restarts the whole
                // sentence, or two content words repeat. "the parser, no wait, the parser is already
                // covered" repeats a phrase without replacing it.
                if sameShape || (k == sentenceStart && (span.strong || twoWords))
                    || (span.strong && twoWords && !functionWords.contains(first)) {
                    return rebuilt(keeping: k, [], resumingAt: e)
                }
            } else if span.strong, pronouns.contains(first), e + 1 < count, !functionWords.contains(cores[e + 1]),
                      let k = anchor(1), k > sentenceStart {
                // "My flight lands on Thursday. No wait, it lands on Friday."
                return rebuilt(keeping: k, [], resumingAt: e + 1)
            }

            if let end = replacementEnd {
                let n = end - e
                // "on the sticky note, I mean in the password manager"
                if prepositions.contains(first), n <= 5, before.count >= n, prepositions.contains(cores[s - n]) {
                    return rebuilt(keeping: s - n, [], resumingAt: e)
                }
                // The same last word: "fetch user, no wait, load user". The words before it must line up
                // too, a function word for a function word and a pronoun only for itself: "the limit to
                // ten requests, actually let's allow twenty requests" is a new clause, not the same
                // phrase said again, and putting it in the old one's place leaves "the let's allow".
                if (2...4).contains(n), before.count >= n, cores[end - 1] == cores[s - 1],
                   (0..<n).allSatisfy({ i in
                       let old = cores[s - n + i], new = cores[e + i]
                       if pronouns.contains(old) || pronouns.contains(new) { return old == new }
                       return functionWords.contains(old) == functionWords.contains(new)
                   }) {
                    return rebuilt(keeping: s - n, [], resumingAt: e)
                }
                // One word after an unmistakable phrase replaces the one word before it:
                // "to staging, sorry, I meant production".
                if span.hasUnambiguous, n == 1, before.count >= 2, !functionWords.contains(first) {
                    return rebuilt(keeping: s - 1, [], resumingAt: e)
                }
            }
        }
        return nil
    }
}
