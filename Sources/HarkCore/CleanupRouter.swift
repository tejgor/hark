import Foundation

/// Decides whether a transcript needs the LLM or whether the rule pass is
/// already good enough. Phonon-2 output is punctuated and cased, so after the
/// rules strip um/uh and stutters most short dictations are done; only the
/// things rules cannot do go to the model. Skipping the LLM is both the
/// biggest speed win (0 ms instead of ~100 ms) and what lets the model stay
/// unloaded most of the time.
public enum CleanupRouter {

    public enum Reason: String, Sendable {
        case selfCorrection, residualFiller, list, spokenFormatting, numbers, runOn, formalTone
    }

    /// Self-corrections and restarts: "Tuesday, no wait, Wednesday".
    static let correction = #"\b(no wait|wait no|wait,? no|actually|i mean|or rather|make that|let me rephrase|correction|sorry,? i meant|no no)\b"#
    /// Fillers the rules leave alone because they can also be real words.
    static let filler = #"\b(you know|kind of|sort of|basically|literally)\b|,\s*like,"#
    /// Enumerations that should become a list.
    static let list = #"\b(firstly|secondly|thirdly|number one|number two|bullet point|first of all)\b|\bfirst\b[^.?!]{0,80}\bsecond\b"#
    /// Formatting spoken out loud that Phonon-2 may transcribe literally.
    static let spoken = #"\b(question mark|exclamation (mark|point)|comma|full stop|colon|semicolon|open quote|close quote|dot com|at gmail|all caps)\b"#
    /// Numbers, money, times and dates still written as words.
    static let numbers = #"\b(hundred|thousand|million|billion|percent|dollars?|euros?|pounds|o'clock|half past|quarter (past|to))\b|\b(twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)[- ](one|two|three|four|five|six|seven|eight|nine)\b|\b(one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)( (fifteen|thirty|forty[- ]five))? ?[ap]\.?m\b"#

    public static func reason(for text: String, tone: Tone, minWords: Int) -> Reason? {
        let words = RuleCleaner.wordCount(text)
        guard words >= minWords else { return nil }
        if matches(text, correction) { return .selfCorrection }
        if matches(text, filler) { return .residualFiller }
        if matches(text, list) { return .list }
        if matches(text, spoken) { return .spokenFormatting }
        if matches(text, numbers) { return .numbers }
        // Long stretches with almost no sentence breaks read badly; let the model punctuate.
        let breaks = text.filter { ".?!\n".contains($0) }.count
        if words >= 35 && breaks * 25 < words { return .runOn }
        // Email deserves a grammar pass even when nothing obvious is wrong.
        if tone == .formal && words >= 12 { return .formalTone }
        return nil
    }

    public static func needsLLM(_ text: String, tone: Tone, minWords: Int) -> Bool {
        reason(for: text, tone: tone, minWords: minWords) != nil
    }

    private static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
