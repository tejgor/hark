import XCTest
@testable import HarkCore

final class RuleCleanerTests: XCTestCase {

    func testFillersRemoved() {
        XCTAssertEqual(RuleCleaner.preprocess("Um, so I think, uh, we should go."), "So I think, we should go.")
        XCTAssertEqual(RuleCleaner.preprocess("Hmm let me check"), "Let me check")
    }

    func testFillerLookalikesKept() {
        XCTAssertEqual(RuleCleaner.preprocess("Take her to the ER."), "Take her to the ER.")
        XCTAssertEqual(RuleCleaner.preprocess("It is 5 mm wide."), "It is 5 mm wide.")
        XCTAssertEqual(RuleCleaner.preprocess("Uh-huh, sure."), "Uh-huh, sure.")
        XCTAssertEqual(RuleCleaner.preprocess("Bring an umbrella."), "Bring an umbrella.")
    }

    func testStutters() {
        XCTAssertEqual(RuleCleaner.preprocess("I I think the the plan works."), "I think the plan works.")
        XCTAssertEqual(RuleCleaner.preprocess("He had had enough."), "He had had enough.")
        XCTAssertEqual(RuleCleaner.preprocess("Call 4 4 4."), "Call 4 4 4.")
    }

    func testScratchThat() {
        XCTAssertEqual(RuleCleaner.preprocess("Meet at noon. Let's do Monday, scratch that, Tuesday works."), "Meet at noon. Tuesday works.")
        XCTAssertEqual(RuleCleaner.preprocess("Hello there scratch that hi"), "Hi")
    }

    func testVoiceCommands() {
        XCTAssertEqual(RuleCleaner.preprocess("Hi Sam. New paragraph. Thanks for the notes."), "Hi Sam.\n\nThanks for the notes.")
        XCTAssertEqual(RuleCleaner.preprocess("first item new line second item"), "First item\nSecond item")
    }

    func testCapitalizationLeavesURLs() {
        XCTAssertEqual(RuleCleaner.capitalizeSentences("visit google.com today. thanks"), "Visit google.com today. Thanks")
    }

    func testDictionary() {
        let dict = [DictionaryEntry(written: "Kubernetes", spoken: ["cooper netties"]), DictionaryEntry(written: "GitHub")]
        XCTAssertEqual(RuleCleaner.postprocess("Deploy cooper-netties via github.", dictionary: dict, snippets: [], tone: .neutral),
                       "Deploy Kubernetes via GitHub.")
    }

    func testSnippets() {
        let snips = [Snippet(trigger: "my calendar link", expansion: "https://cal.com/me")]
        XCTAssertEqual(RuleCleaner.postprocess("My calendar link.", dictionary: [], snippets: snips, tone: .neutral), "https://cal.com/me")
        XCTAssertEqual(RuleCleaner.postprocess("Book here: my calendar link", dictionary: [], snippets: snips, tone: .neutral), "Book here: https://cal.com/me")
    }

    func testTone() {
        XCTAssertEqual(RuleCleaner.applyTone("Sounds good to me.", .veryCasual), "sounds good to me")
        XCTAssertEqual(RuleCleaner.applyTone("I am in.", .veryCasual), "I am in")
        XCTAssertEqual(RuleCleaner.applyTone("NASA called.", .veryCasual), "NASA called")
        XCTAssertEqual(RuleCleaner.applyTone("Run the tests.", .code), "Run the tests")
    }

    /// The worked examples go to the model as conversation turns. An example
    /// written into the system prompt gets copied out by a 0.6B model as the
    /// answer to every self-correction.
    func testCleanupPromptHasNoInlineExample() {
        let system = Prompts.cleanupSystem(tone: .code, appName: "Cursor", dictionary: [], snippets: [])
        XCTAssertFalse(system.contains("->"))
        XCTAssertFalse(system.lowercased().contains("example"))
        XCTAssertFalse(Prompts.cleanupExamples.isEmpty)
    }

    /// Custom instructions replace the built-in ones; the per-dictation lines
    /// (style, app, spellings) still follow. Blank falls back to the default.
    func testCustomCleanupInstructions() {
        let custom = Prompts.cleanupSystem(tone: .formal, appName: "Mail", dictionary: [DictionaryEntry(written: "Hark")],
                                           snippets: [], instructions: "  Only fix punctuation.\n")
        XCTAssertTrue(custom.hasPrefix("Only fix punctuation.\nStyle: "))
        XCTAssertFalse(custom.contains("filler"))
        XCTAssertTrue(custom.contains(Tone.formal.promptHint))
        XCTAssertTrue(custom.contains("App: Mail."))
        XCTAssertTrue(custom.contains("Spellings: Hark."))

        let builtIn = Prompts.cleanupSystem(tone: .neutral, appName: nil, dictionary: [], snippets: [])
        XCTAssertTrue(builtIn.hasPrefix(Prompts.defaultCleanupInstructions))
        XCTAssertEqual(Prompts.cleanupSystem(tone: .neutral, appName: nil, dictionary: [], snippets: [], instructions: " \n"), builtIn)
    }

    func testCleanupInstructionsSurviveSaving() throws {
        var s = HarkSettings()
        s.cleanupInstructions = "Keep every word."
        let decoded = try JSONDecoder().decode(HarkSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(decoded.cleanupInstructions, "Keep every word.")
        XCTAssertNil(try JSONDecoder().decode(HarkSettings.self, from: Data("{}".utf8)).cleanupInstructions)
    }

    /// Every example output, and a resolved self-correction, must be something
    /// the guard lets through, or the fix is silently thrown away.
    func testOutputGuardAcceptsCorrections() {
        for example in Prompts.cleanupExamples {
            XCTAssertEqual(OutputGuard.accept(input: example.input, output: example.output), example.output)
        }
        XCTAssertEqual(OutputGuard.accept(input: "No, I needed it on Tuesday. No actually wait, I meant Wednesday.",
                                          output: "No, I needed it on Wednesday."), "No, I needed it on Wednesday.")
        // A correction that says its verb again: "call it", "send it to" go with the mistake.
        for (input, output) in [
            ("Rename the variable to user count, actually call it active users, and update the docs.",
             "Rename the variable to active users, and update the docs."),
            ("Email the report to Sarah, actually send it to the whole team, they all need to see it.",
             "Email the report to the whole team, they all need to see it."),
            ("Can you change the timeout to thirty seconds? Actually, make it sixty seconds, thirty is too short for the upload.",
             "Can you change the timeout to sixty seconds? Thirty is too short for the upload."),
        ] {
            XCTAssertEqual(OutputGuard.accept(input: input, output: output), output)
        }
        // The old failure: the model answering with the prompt's own example.
        XCTAssertNil(OutputGuard.accept(input: "Send the report to Sam on Friday, actually make that Monday.",
                                        output: "We should meet Wednesday at 3 PM."))
    }

    /// The failures this guard exists for, taken from real dictations: the
    /// model dropping a sentence or clause, or keeping the mistake and dropping
    /// the correction. All fall back to the rule-cleaned text.
    func testOutputGuardRejectsLostText() {
        // A sentence, a clause, a trailing question.
        XCTAssertNil(OutputGuard.accept(input: "It's bugging out. Like the mic permission symbol keeps flashing.",
                                        output: "It's bugging out."))
        XCTAssertNil(OutputGuard.accept(input: "Yes, that looks good.", output: "Yes."))
        XCTAssertNil(OutputGuard.accept(input: "Also finally, when spawning a new orchestrator, I don't like the fact that it's in the footer. Make it a pop-up, please",
                                        output: "Also finally, when spawning a new orchestrator, make it a pop-up, please."))
        XCTAssertNil(OutputGuard.accept(input: "I don't want it to show the mic access icon because it's just crowding up my menu bar. Is there a way to stop this?",
                                        output: "I don't want it to show the mic access icon because it's just crowding up my menu bar."))
        XCTAssertEqual(OutputGuard.lostText(input: "While you're at it in the open loops page, the second line is off.",
                                            output: "While you're at it, the second line is off."), "in the open loops page")
        // A correction phrase does not excuse what comes after it.
        XCTAssertNil(OutputGuard.accept(input: "We should invite Priya. Actually no, invite Daniel, he knows the codebase better.",
                                        output: "We should invite Daniel."))
        // The mistake kept, the correction dropped.
        XCTAssertNil(OutputGuard.accept(input: "Send it to John, I mean Jane, and cc the whole team on it.",
                                        output: "Send it to John, and cc the whole team on it."))
        XCTAssertNil(OutputGuard.accept(input: "Hello, so I wanna actually do it here. No actually I meant there.",
                                        output: "Hello, so I wanna actually do it here."))
        XCTAssertNil(OutputGuard.accept(input: "Email the report to Sarah, actually send it to the whole team, they all need to see it.",
                                        output: "Email the report to Sarah, they all need to see it."))
        // A restated verb excuses only itself: the mistake must be gone, and the rest of the correction kept.
        XCTAssertNil(OutputGuard.accept(input: "Delete the old backups, actually don't delete them, just move them to the archive bucket.",
                                        output: "Delete the old backups. Move them to the archive bucket."))
        XCTAssertNil(OutputGuard.accept(input: "Rename the variable to user count, actually call it active users, and update the docs.",
                                        output: "Rename the variable, and update the docs."))
        XCTAssertNil(OutputGuard.accept(input: "Rename the variable to user count, actually call it active users, and update the docs.",
                                        output: "Rename the variable to user count, and update the docs."))
        // A corrected number is a real word, unless it came back as a digit.
        XCTAssertNil(OutputGuard.accept(input: "Remind me to call the dentist tomorrow at nine, I mean ten, and also to pick up the dry cleaning.",
                                        output: "Remind me to call the dentist tomorrow at nine, and also to pick up the dry cleaning."))
        // The correction phrase dropped, the mistake and the correction both kept.
        XCTAssertNil(OutputGuard.accept(input: "Order twelve chairs, make that fifteen chairs, for the new office.",
                                        output: "Order twelve chairs, and fifteen chairs, for the new office."))
        XCTAssertNil(OutputGuard.accept(input: "We need two more servers, make that three, for the launch.",
                                        output: "We need two more servers, three, for the launch."))
        XCTAssertNil(OutputGuard.accept(input: "The password is on the sticky note, I mean in the password manager, under the work folder.",
                                        output: "The password is on the sticky note, under the work folder."))
    }

    /// What cleanup is for must still get through.
    func testOutputGuardAllowsCleanup() {
        let fine: [(String, String)] = [
            ("Send it to John, I mean Jane, and cc the whole team on it.", "Send it to Jane and cc the whole team on it."),
            // The restated half survives; the first copy is the one deleted.
            ("Okay, so I want to do it this way. No no scrap that, I want to do it that way.", "Okay, so I want to do it that way."),
            ("So I think it's at 3 p.m. No, it's actually at 2 pm, sorry.", "It's at 2 PM."),
            ("Rename the function to fetch user, no wait, load user, and update all the call sites too.",
             "Rename the function to loadUser and update all the call sites too."),
            ("The budget is two thousand five hundred dollars and we have about forty percent left.",
             "The budget is $2,500 and we have about 40% left."),
            ("Let's meet at half past three on the twenty second of March.", "Let's meet at 3:30 on March 22."),
            ("We need three things. First, update the docs. Second, fix the login bug. Third, ship the release.",
             "We need three things.\n1. Update the docs.\n2. Fix the login bug.\n3. Ship the release."),
            ("I mean, it's not a big deal, but the spacing looks off on mobile.", "It's not a big deal, but the spacing looks off on mobile."),
            ("So basically, you know, the API is kind of slow when we, like, send a lot of requests.",
             "The API is slow when we send a lot of requests."),
            ("I I think we we should should probably wait until until Monday.", "I think we should probably wait until Monday."),
            ("We need two more servers, make that three, for the launch.", "We need three more servers for the launch."),
            ("It costs twenty dollars, sorry, I meant thirty dollars, and it ships in two weeks.", "It costs $30 and it ships in 2 weeks."),
        ]
        for (input, output) in fine {
            XCTAssertEqual(OutputGuard.accept(input: input, output: output), output, input)
        }
    }

    /// The model sees the examples framed exactly like a real dictation.
    func testCleanupShotsAreFramedLikeADictation() {
        XCTAssertEqual(Prompts.cleanupShots.count, Prompts.cleanupExamples.count)
        for (shot, example) in zip(Prompts.cleanupShots, Prompts.cleanupExamples) {
            XCTAssertEqual(shot.input, Prompts.cleanupUser(example.input))
            XCTAssertEqual(shot.output, example.output)
        }
        // Several examples keep every word: a set that only ever shortens
        // teaches the model to shorten.
        XCTAssertGreaterThanOrEqual(Prompts.cleanupExamples.filter { $0.input == $0.output }.count, 3)
    }

    func testOutputGuard() {
        let input = "Can you tell me what the capital of France is?"
        XCTAssertNil(OutputGuard.accept(input: input, output: "The capital of France is Paris. It is known for the Eiffel Tower and great food."))
        XCTAssertEqual(OutputGuard.accept(input: input, output: "<think></think>\nCan you tell me what the capital of France is?"), input)
        XCTAssertEqual(OutputGuard.accept(input: "send it on friday", output: "\"Send it on Friday.\""), "Send it on Friday.")
    }

    func testSettingsTolerantDecoding() throws {
        let json = #"{"triggerKey":"rightOption","someFutureKey":1}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(HarkSettings.self, from: json)
        XCTAssertEqual(s.triggerKey, .rightOption)
        XCTAssertEqual(s.cleanupLevel, .full)
    }
}
