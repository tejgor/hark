import XCTest
@testable import HarkCore

final class CleanupRouterTests: XCTestCase {
    private func route(_ s: String, _ tone: Tone = .neutral) -> CleanupRouter.Reason? {
        CleanupRouter.reason(for: s, tone: tone, minWords: 4)
    }

    func testCleanDictationSkipsLLM() {
        XCTAssertNil(route("Can you send me the report by Friday?"))
        XCTAssertNil(route("Sounds good, see you at the standup."))
        XCTAssertNil(route("Refactor useAuth to return the session.", .code))
        XCTAssertNil(route("Yes."))                 // under minWords
        XCTAssertNil(route("I like this design a lot."))  // "like" as a verb
    }

    func testNeedsLLM() {
        XCTAssertEqual(route("Let's meet Tuesday, no wait, Wednesday at 3."), .selfCorrection)
        XCTAssertEqual(route("We should actually push it to next week."), .selfCorrection)
        XCTAssertEqual(route("It was, like, really hard to set up."), .residualFiller)
        XCTAssertEqual(route("First we ship the beta, second we collect feedback."), .list)
        XCTAssertEqual(route("Is that ready question mark"), .spokenFormatting)
        XCTAssertEqual(route("The budget is three hundred dollars total."), .numbers)
        // A spoken time, once the rules have settled the correction in front of it.
        XCTAssertEqual(route("So let's meet Wednesday at three PM."), .numbers)
        XCTAssertEqual(route("Call me at ten thirty a.m. if you can."), .numbers)
        XCTAssertEqual(route("Thanks for sending the contract over this morning, I will review it by Friday.", .formal), .formalTone)
        let runOn = Array(repeating: "and then we went over the plan", count: 6).joined(separator: " ")
        XCTAssertEqual(route(runOn), .runOn)
    }
}
