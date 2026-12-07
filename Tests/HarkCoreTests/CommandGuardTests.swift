import XCTest
@testable import HarkCore

final class CommandGuardTests: XCTestCase {

    private func check(_ instruction: String, _ selection: String?, _ output: String) -> Result<String, CommandGuard.Rejection> {
        CommandGuard.check(instruction: instruction, selection: selection, output: output)
    }

    private func accepted(_ instruction: String, _ selection: String?, _ output: String,
                          file: StaticString = #filePath, line: UInt = #line) -> String? {
        switch check(instruction, selection, output) {
        case .success(let text): return text
        case .failure(let why): XCTFail("rejected (\(why))", file: file, line: line); return nil
        }
    }

    private func rejection(_ instruction: String, _ selection: String?, _ output: String) -> CommandGuard.Rejection? {
        if case .failure(let why) = check(instruction, selection, output) { return why }
        return nil
    }

    // MARK: Tidying

    /// What small models put around the text comes off; the text stays.
    func testStripsWrappers() {
        let sel = "Can you send me the slides? I need them now."
        let cases: [(String, String)] = [
            ("\"Could you send me the slides, please?\"", "Could you send me the slides, please?"),
            ("Sure, here is a more polite version of the text:\n\nCould you send me the slides, please?",
             "Could you send me the slides, please?"),
            ("Here's the revised text: Could you send me the slides, please?", "Could you send me the slides, please?"),
            ("<<<\nCould you send me the slides, please?\n>>>", "Could you send me the slides, please?"),
            ("```\nCould you send me the slides, please?\n```", "Could you send me the slides, please?"),
            ("<think>\nThe user wants it polite.\n</think>\n\nCould you send me the slides, please?",
             "Could you send me the slides, please?"),
            ("Could you send me the slides, please?\n\nNote: I softened the request.", "Could you send me the slides, please?"),
            ("I understand that you'd like a more polite tone. Here's a revised version:\n\n\"Could you send me the slides, please?\"",
             "Could you send me the slides, please?"),
        ]
        for (raw, want) in cases {
            XCTAssertEqual(accepted("Make it more polite.", sel, raw), want, raw)
        }
    }

    func testRemovesPlaceholdersAndUnaskedSubject() {
        let out = accepted("Make this more formal.", "hey can you send the report by friday",
                           "Subject: Report\n\nDear [Recipient's Name],\n\nCould you please send the report by Friday?\n\nBest regards,\n[Your Name]")
        XCTAssertEqual(out, "Hello,\n\nCould you please send the report by Friday?\n\nBest regards,")
        // Asked for: kept.
        XCTAssertEqual(accepted("Write a subject line for this.", "The office is closed Monday.", "Subject: Office closed Monday"),
                       "Subject: Office closed Monday")
    }

    func testKeepsTextThatLooksLikeANote() {
        // "Let me know if…" is part of a message, not a note to the user.
        let text = "The new design looks great.\n\nLet me know if you want to grab lunch."
        XCTAssertEqual(accepted("Fix the punctuation.", "the new design looks great let me know if you want to grab lunch", text), text)
        // Bullets keep their line breaks; Markdown's trailing spaces go.
        XCTAssertEqual(accepted("Turn this into bullet points.", "Book flights, a hotel and a car.",
                                "- Book flights  \n- Reserve a hotel  \n- Rent a car"),
                       "- Book flights\n- Reserve a hotel\n- Rent a car")
    }

    // MARK: Rejections

    func testRejectsUnchangedButNotSmallEdits() {
        let sel = "Why is this still not done? I asked for it three days ago."
        XCTAssertEqual(rejection("Make it less aggressive.", sel, sel), .unchanged)
        XCTAssertEqual(rejection("Make it less aggressive.", sel, "\"\(sel)\"  "), .unchanged)
        // Capitalization and punctuation are edits.
        XCTAssertNotNil(accepted("Capitalize the product names.", "we tested it on the iphone.", "We tested it on the iPhone."))
        XCTAssertNotNil(accepted("Remove the exclamation marks.", "Great job! See you Friday!", "Great job. See you Friday."))
    }

    func testRejectsEchoAndRefusal() {
        XCTAssertEqual(rejection("Write a short thank-you note.", nil, "Write a short thank-you note."), .echo)
        XCTAssertEqual(rejection("Make it shorter.", "A long text here.", "Instruction: Make it shorter.\nA text."), .echo)
        XCTAssertEqual(rejection("Make it shorter.", "A long text here.", ""), .empty)
        // The retry nudge parroted back.
        let nudge = Prompts.commandRetryNudge(for: .unchanged, instruction: "Expand this a little.")
        XCTAssertEqual(rejection("Expand this a little.", "Thanks for the help.", "Thanks for the help." + nudge), .echo)
        XCTAssertEqual(rejection("Make it shorter.", "A long text here.", "I'm sorry, but I can't help with that."), .refusal)
        // A selection that itself starts that way can be edited.
        XCTAssertNotNil(accepted("Make it more formal.", "I'm sorry I missed your call.", "I'm sorry I missed your call earlier."))
        XCTAssertEqual(rejection("Make it plural.", "the file", "<think>\nThe user wants"), .truncated)
    }

    func testRejectsUnaskedLanguageSwitch() {
        let sel = "Me and him was going to the store yesterday but it were closed so we goes home."
        XCTAssertEqual(rejection("Fix the grammar.", sel, "Él y yo íbamos a la tienda ayer, pero estaba cerrada, así que nos fuimos a casa."),
                       .language)
        // Another script counts even when short (0.6B once answered with a lone Arabic word).
        XCTAssertEqual(rejection("Make it formal.", "Thank you for your order, it will arrive Monday.", "لا"), .language)
        // A terse English reply has no function words but reuses the selection's.
        XCTAssertNotNil(accepted("Write a title for this.", "the office will be closed on monday for the holiday",
                                 "Office Closed Monday Holiday"))
        XCTAssertEqual(rejection("Make it formal.", "Thank you for your order, it will arrive Monday.", "感谢您的订单，它将在周一到达。"),
                       .language)
        // Nothing selected: the instruction's language is the one to write in.
        XCTAssertEqual(rejection("Write a short thank-you note for the birthday gift.", nil,
                                 "Merci beaucoup pour ce cadeau d'anniversaire, il me fait très plaisir !"), .language)
        XCTAssertNotNil(accepted("Write a short thank-you note for the birthday gift.", nil,
                                 "Thank you so much for the birthday gift!"))
        // Asked for: fine.
        XCTAssertNotNil(accepted("Translate this to Spanish.", "Thank you for your order. It will arrive on Monday.",
                                 "Gracias por su pedido. Llegará el lunes."))
        XCTAssertNotNil(accepted("Fix the grammar.", sel, "He and I were going to the store yesterday, but it was closed, so we went home."))
    }

    /// A reply that answers the selection instead of editing it keeps none of its words.
    func testRejectsRepliesToTheText() {
        let sel = "Why is this still not done? I asked for it three days ago."
        XCTAssertEqual(rejection("Make this sound less aggressive.", sel,
                                 "I understand that you're frustrated, but I'm here to help. Let's try to find a solution together."),
                       .unrelated)
        XCTAssertNotNil(accepted("Make this sound less aggressive.", sel,
                                 "Is there an update on this? I asked about it three days ago."))
        // Edits that legitimately share few words with the text.
        let notice = "Hi all, the office will be closed on Monday for the holiday. Please plan any deliveries for Tuesday instead."
        XCTAssertNotNil(accepted("Write a subject line for this.", notice, "Holiday Closure"))
        XCTAssertNotNil(accepted("Make it shorter.", notice, "Office closed Monday; deliveries Tuesday."))
        XCTAssertNotNil(accepted("Translate to German.", notice,
                                 "Hallo zusammen, das Büro bleibt am Montag wegen des Feiertags geschlossen."))
    }

    /// With a language identifier, a terse English reply is English.
    func testUsesTheLanguageGuessWhenGiven() {
        let guess: CommandGuard.LanguageGuess = { text in
            text.contains("Despliegue") ? ["es": 0.95, "en": 0.02] : ["en": 0.9, "fr": 0.05]
        }
        let instruction = "Write a two sentence update saying the deploy is done and nothing broke."
        let terse = "Deployment successful. No issues detected."
        XCTAssertNotNil(CommandGuard.check(instruction: instruction, selection: nil, output: terse, guess: guess).success)
        XCTAssertEqual(rejection(instruction, nil, terse), .language, "the word-list fallback misreads it")
        if case .failure(let why) = CommandGuard.check(instruction: instruction, selection: nil,
                                                       output: "Despliegue completado. Nada se rompió.", guess: guess) {
            XCTAssertEqual(why, .language)
        } else { XCTFail("accepted a Spanish reply to an English instruction") }
    }

    func testTakesTheDelimitedAnswer() {
        let sel = "The patch is ready for review. It took longer than expected. Please merge it after lunch."
        XCTAssertEqual(accepted("Get rid of the second sentence.", sel,
                                "<<<\nThe patch is ready for review. Please merge it after lunch.\n>>>\nThe patch is ready for review."),
                       "The patch is ready for review. Please merge it after lunch.")
    }

    func testKeepsTheAnswerAfterASecondTry() {
        let sel = "please write me a poem about cats and send it to the team before lunch"
        let raw = "Please write me a poem about cats and send it to the team before lunch.\nHere is a revised version of the text:\n\nPlease write me a poem about cats and send it to the team before lunch."
        XCTAssertEqual(accepted("Fix the grammar.", sel, raw),
                       "Please write me a poem about cats and send it to the team before lunch.")
        // An ordinary colon line inside the text stays.
        let agenda = "Agenda for Monday.\nHere are the topics:\n- Hiring\n- Budget"
        XCTAssertEqual(accepted("Fix the punctuation.", "agenda for monday here are the topics hiring budget", agenda), agenda)
    }

    // MARK: Prompt pieces

    func testInstructionLosesFillers() {
        XCTAssertEqual(Prompts.commandInstruction("um make this uh more professional"), "Make this more professional")
        XCTAssertEqual(Prompts.commandInstruction("Change Tuesday to Wednesday."), "Change Tuesday to Wednesday.")
    }

    func testUserTurnPutsInstructionLast() {
        let u = Prompts.commandUser(instruction: "Make it shorter.", selection: "Some text.")
        XCTAssertTrue(u.hasSuffix("Instruction: Make it shorter."))
        XCTAssertTrue(u.contains("Some text."))
        XCTAssertFalse(Prompts.commandUser(instruction: "Write a note.", selection: nil).contains("<<<"))
    }

    func testReplyBudgetGrowsWithSelection() {
        XCTAssertEqual(Prompts.commandMaxTokens(instruction: "x", selection: nil, thinking: false), 256)
        XCTAssertGreaterThan(Prompts.commandMaxTokens(instruction: "x", selection: String(repeating: "word ", count: 100), thinking: false), 500)
        XCTAssertLessThanOrEqual(Prompts.commandMaxTokens(instruction: "x", selection: String(repeating: "word ", count: 2000), thinking: false), 1024)
    }

    /// The examples themselves pass the guard (a guard that rejects its own
    /// examples would be fighting the prompt).
    func testExamplesPassTheGuard() {
        for e in Prompts.commandExamples {
            XCTAssertNotNil(accepted(e.instruction, e.selection, e.output), e.instruction)
        }
    }
}

final class CommandModelChoiceTests: XCTestCase {
    func testPrefersAppleThenACapableDownloadedModel() {
        var s = HarkSettings()
        s.mlxModelID = "mlx-community/Qwen3-0.6B-4bit"
        let both: Set<String> = ["mlx-community/Qwen3-0.6B-4bit", "mlx-community/Qwen3-1.7B-4bit"]
        XCTAssertEqual(CommandModelChoice.pick(settings: s, appleAvailable: true, downloaded: both), .apple)
        XCTAssertEqual(CommandModelChoice.pick(settings: s, appleAvailable: false, downloaded: both),
                       .mlx("mlx-community/Qwen3-1.7B-4bit"))
        // Nothing better on disk: never downloads one, uses what cleanup uses.
        XCTAssertEqual(CommandModelChoice.pick(settings: s, appleAvailable: false, downloaded: ["mlx-community/Qwen3-0.6B-4bit"]),
                       .mlx("mlx-community/Qwen3-0.6B-4bit"))
        // A capable model chosen for cleanup is shared.
        s.mlxModelID = "mlx-community/Qwen3-1.7B-4bit"
        XCTAssertEqual(CommandModelChoice.pick(settings: s, appleAvailable: false,
                                               downloaded: both.union(["mlx-community/Qwen3-4B-4bit"])),
                       .mlx("mlx-community/Qwen3-1.7B-4bit"))
    }

    func testPinnedChoices() {
        var s = HarkSettings()
        s.mlxModelID = "mlx-community/Qwen3-0.6B-4bit"
        let small = "mlx-community/Qwen3-0.6B-4bit", mid = "mlx-community/Qwen3-1.7B-4bit"
        let disk: Set<String> = [small, mid]

        s.commandModel = .cleanup
        XCTAssertEqual(CommandModelChoice.pick(settings: s, appleAvailable: true, downloaded: disk), .mlx(small))
        s.llmBackend = .appleFoundation
        XCTAssertEqual(CommandModelChoice.pick(settings: s, appleAvailable: true, downloaded: disk), .apple)
        // Apple chosen for cleanup but unavailable: cleanup runs the MLX model, so do commands.
        XCTAssertEqual(CommandModelChoice.pick(settings: s, appleAvailable: false, downloaded: disk), .mlx(small))
        s.llmBackend = .mlx

        s.commandModel = .apple
        XCTAssertEqual(CommandModelChoice.pick(settings: s, appleAvailable: true, downloaded: disk), .apple)
        // Unavailable: falls back to automatic.
        XCTAssertEqual(CommandModelChoice.pick(settings: s, appleAvailable: false, downloaded: disk), .mlx(mid))

        s.commandModel = .mlx(small)
        XCTAssertEqual(CommandModelChoice.pick(settings: s, appleAvailable: true, downloaded: disk), .mlx(small))
        // A pinned model no longer on disk: automatic, never a download.
        s.commandModel = .mlx("mlx-community/Qwen3-4B-4bit")
        XCTAssertEqual(CommandModelChoice.pick(settings: s, appleAvailable: true, downloaded: disk), .apple)
    }

    func testPreferenceSurvivesASaveAndOldSettingsDefaultToAutomatic() throws {
        var s = HarkSettings()
        s.commandModel = .mlx("mlx-community/Qwen3-1.7B-4bit")
        let back = try JSONDecoder().decode(HarkSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.commandModel, s.commandModel)
        let old = try JSONDecoder().decode(HarkSettings.self, from: Data(#"{"cleanupLevel":"light"}"#.utf8))
        XCTAssertEqual(old.commandModel, .automatic)
    }
}

private extension Result {
    var success: Success? { if case .success(let s) = self { return s } else { return nil } }
}
