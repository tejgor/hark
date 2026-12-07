import XCTest
@testable import HarkCore

final class SelfCorrectionsTests: XCTestCase {

    private func resolved(_ s: String) -> String { RuleCleaner.preprocess(s, resolvingCorrections: true) }

    /// Corrections with an unmistakable shape are settled by the rules.
    func testResolvesClearCorrections() {
        let cases: [(String, String)] = [
            // Same kind of word: numbers, days, months, times.
            ("Let's do the launch on Monday, no wait, Tuesday, because the build isn't ready.",
             "Let's do the launch on Tuesday, because the build isn't ready."),
            ("The meeting is at four, sorry, I meant five, in the big conference room.", "The meeting is at five, in the big conference room."),
            ("Remind me to call the dentist tomorrow at nine, I mean ten, and also to pick up the dry cleaning.",
             "Remind me to call the dentist tomorrow at ten, and also to pick up the dry cleaning."),
            ("Set the timeout to thirty seconds, actually make that sixty seconds, and retry twice.",
             "Set the timeout to sixty seconds, and retry twice."),
            ("We need two more servers, make that three, for the launch.", "We need three more servers, for the launch."),
            ("Tell them I'll be twenty minutes late, actually make that thirty.", "Tell them I'll be thirty minutes late."),
            ("Change the font size to fourteen. No wait, sixteen. And make the headings bold.",
             "Change the font size to sixteen. And make the headings bold."),
            ("The call is at 3 PM, no wait, 4 PM, on Thursday.", "The call is at 4 PM, on Thursday."),
            ("Move the meeting to 2:30, no wait, 3:30.", "Move the meeting to 3:30."),
            ("I need it by June, sorry, I meant July.", "I need it by July."),
            ("Let's meet on Tuesday. Actually I mean Wednesday, sorry.", "Let's meet on Wednesday."),
            ("Tuesday, actually I mean Wednesday.", "Wednesday."),
            ("So let's meet Tuesday, no wait, Wednesday at three PM.", "So let's meet Wednesday at three PM."),
            ("so we should meet tuesday no wait wednesday at like three pm", "So we should meet wednesday at like three pm"),
            ("I'll be there at nine, actually no, ten so start without me.", "I'll be there at ten so start without me."),
            // A name for a name.
            ("Send it to John, I mean Jane, and cc the whole team on it.", "Send it to Jane, and cc the whole team on it."),
            // A restart from a repeated word.
            ("Email the invoice to accounting, no wait, to finance, before noon.", "Email the invoice to finance, before noon."),
            ("Use the blue button, or rather the green one, for the confirm action.", "Use the green one, for the confirm action."),
            ("We should invite Priya. Actually no, invite Daniel, he knows the codebase better.",
             "We should invite Daniel, he knows the codebase better."),
            ("Turn left at the bank, wait no, turn right at the bank, and then go straight.", "Turn right at the bank, and then go straight."),
            ("Hello, yeah, so let's meet on Tuesday. No actually on Wednesday.", "Hello, yeah, so let's meet on Wednesday."),
            ("Let's do it tomorrow. No, actually, let's do it yesterday.", "Let's do it yesterday."),
            ("I want the title in bold. Actually no, I want it in italics.", "I want it in italics."),
            ("Okay, so I want to do it this way. No no scrap that, I want to do it that way.", "Okay, so I want to do it that way."),
            ("Let's use Postgres for this. Actually, scratch that, let's use SQLite.", "Let's use SQLite."),
            ("Yeah, so how should the notes work going forward, taking into mind all these actually scrap that, taking into mind this new system of working.",
             "Yeah, so how should the notes work going forward, taking into mind this new system of working."),
            ("My flight lands on Thursday. No wait, it lands on Friday morning.", "My flight lands on Friday morning."),
            ("The file is in the downloads folder, I mean the documents folder.", "The file is in the documents folder."),
            ("The function returns a string, sorry, I meant an integer.", "The function returns an integer."),
            ("Schedule it for next Tuesday, I mean next Thursday, at noon.", "Schedule it for next Thursday, at noon."),
            // Same shape, same last word, one word for one word.
            ("The password is on the sticky note, I mean in the password manager, under the work folder.",
             "The password is in the password manager, under the work folder."),
            ("Rename the function to fetch user, no wait, load user, and update all the call sites too.",
             "Rename the function to load user, and update all the call sites too."),
            ("Deploy it to staging, sorry, I meant production, after the tests pass.", "Deploy it to production, after the tests pass."),
            ("Hello, so I wanna actually do it here. No actually I meant there.", "Hello, so I wanna actually do it there."),
            ("Set it to true, no wait, false.", "Set it to false."),
            // "make it" straight after a correction phrase is one too.
            ("Set the timeout to thirty seconds, actually make it sixty seconds, and retry twice.",
             "Set the timeout to sixty seconds, and retry twice."),
            ("Can you change the timeout to thirty seconds? Actually, make it sixty seconds, thirty is too short for the upload.",
             "Can you change the timeout to sixty seconds, thirty is too short for the upload."),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(resolved(input), expected, input)
        }
    }

    /// The same words used any other way are not touched: the model, not a
    /// rule, decides what "actually" means here.
    func testLeavesEverythingElseAlone() {
        let untouched = [
            "I actually think the first version was better, so let's revert the change.",
            "I mean, it's not a big deal, but the spacing looks off on mobile.",
            "No, actually I think it's fine, but just log this so that we can come back to it and add it if needed.",
            "Yeah, I mean this summary that you just given me is also confusing.",
            "Okay, I mean this seems okay, but I just want to make sure that we're not compromising on the coaching.",
            "So I'm just trying to figure out if we can make that more expressive and more useful somehow.",
            "Make that button bigger and move the logo to the top left corner.",
            "Can we make that section collapsible so it takes up less space?",
            "What do you actually think about the headset button approach?",
            "I actually really enjoyed the talk, and I mean that sincerely.",
            "No wait, don't close it yet. I still need to copy the error message.",
            "He said no, wait for the signal before you start.",
            "I like the first design, actually, the colors are great.",
            "We met on Monday, I mean, it was a long meeting.",
            "Send it Monday, actually Tuesday works too.",
            "Send it Monday, no wait, Tuesday works better for everyone.",
            "I'll come Monday, actually Tuesday and Wednesday are also free.",
            "She arrives Tuesday. Actually, Wednesday is also a holiday.",
            "The server has eight cores, actually sixteen threads if you count hyperthreading.",
            "I have three cats, no wait, did I tell you about the dog?",
            "Add tests for the parser, I mean the parser is the riskiest part.",
            "Add tests for the parser, no wait, the parser is already covered.",
            "We need the design, I mean the deadline is Friday.",
            "It's on the left, actually on the left side of the second shelf.",
            "Call me at five, I mean it this time.",
            // Two names before the phrase: which one is corrected is a judgement call.
            "Ping Alice on Slack, I mean Bob.",
            // No word before the phrase lines up with what follows.
            "Delete the old logs. Actually no, keep them for a week.",
            "So I think it's at 3 p.m. No, it's actually at 2 pm, sorry.",
            // The same last word, but a new clause rather than the same phrase again.
            "Bump the limit to ten requests, actually let's allow twenty requests.",
            "Raise the cap to fifty users. No wait, we should support eighty users.",
            // "make it" on its own is a request.
            "If the list is long, make it scrollable.",
            "Bring the big report, make it a short one.",
        ]
        for text in untouched {
            XCTAssertEqual(resolved(text), text)
        }
    }

    /// Light cleanup does not resolve corrections.
    func testOnlyWhenAsked() {
        let text = "Let's meet on Monday, no wait, Tuesday."
        XCTAssertEqual(RuleCleaner.preprocess(text), text)
        XCTAssertEqual(resolved(text), "Let's meet on Tuesday.")
    }
}
