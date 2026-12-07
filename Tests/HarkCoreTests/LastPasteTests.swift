import XCTest
@testable import HarkCore

final class LastPasteTests: XCTestCase {
    func testSameToleratesWhatAppsDoToPlainText() {
        XCTAssertTrue(LastPaste.same("Let's meet at 3.", "Let’s meet at 3."))
        XCTAssertTrue(LastPaste.same("one\r\ntwo", "one\ntwo"))
        XCTAssertTrue(LastPaste.same("a\u{00A0}b", "a b"))
        XCTAssertTrue(LastPaste.same("Hello there.\n", "Hello there."))
        XCTAssertTrue(LastPaste.same("He said “hi” — then left", "He said \"hi\" - then left"))
        XCTAssertFalse(LastPaste.same("Hello there.", "Hello there"))
        XCTAssertFalse(LastPaste.same("Earlier text. Hello there.", "Hello there."))
        XCTAssertFalse(LastPaste.same("", "Hello"))
    }

    func testRangeBeforeCaret() {
        let pasted = "See you Wednesday."
        let value = "Hi Sam. See you Wednesday. Thanks"
        let caret = ("Hi Sam. See you Wednesday." as NSString).length
        XCTAssertEqual(LastPaste.rangeBeforeCaret(value: value, caret: caret, pasted: pasted),
                       NSRange(location: 8, length: (pasted as NSString).length))
        // The caret moved, or the text before it isn't the paste.
        XCTAssertNil(LastPaste.rangeBeforeCaret(value: value, caret: caret - 1, pasted: pasted))
        XCTAssertNil(LastPaste.rangeBeforeCaret(value: "Hi Sam. See you Thursday.", caret: 25, pasted: pasted))
        // Out of bounds.
        XCTAssertNil(LastPaste.rangeBeforeCaret(value: "short", caret: 5, pasted: pasted))
        XCTAssertNil(LastPaste.rangeBeforeCaret(value: value, caret: 999, pasted: pasted))
        XCTAssertNil(LastPaste.rangeBeforeCaret(value: value, caret: 3, pasted: ""))
    }

    func testRangeBeforeCaretCountsUTF16() {
        let pasted = "Great 👍🏽 see you"
        let value = "ok. " + pasted
        let caret = (value as NSString).length
        XCTAssertEqual(LastPaste.rangeBeforeCaret(value: value, caret: caret, pasted: pasted)?.location, 4)
    }

    func testSurface() {
        XCTAssertEqual(LastPaste.surface(bundleID: "com.mitchellh.ghostty", domClasses: [], labels: [], role: nil), .terminal)
        XCTAssertEqual(LastPaste.surface(bundleID: "com.apple.TextEdit", domClasses: [], labels: [], role: "AXTextArea"), .text)
        // Cursor: the integrated terminal, the editor, and an element it won't describe.
        let cursor = "com.todesktop.230313mzl4w4u92"
        XCTAssertEqual(LastPaste.surface(bundleID: cursor, domClasses: ["xterm-helper-textarea"], labels: [], role: "AXTextArea"), .terminal)
        XCTAssertEqual(LastPaste.surface(bundleID: cursor, domClasses: [], labels: ["Terminal 1, zsh"], role: "AXTextArea"), .terminal)
        XCTAssertEqual(LastPaste.surface(bundleID: cursor, domClasses: ["inputarea"], labels: ["Editor content"], role: "AXTextArea"), .text)
        XCTAssertEqual(LastPaste.surface(bundleID: cursor, domClasses: [], labels: [], role: nil), .unknown)
        // xterm.js anywhere (a web terminal in a browser) is a terminal.
        XCTAssertEqual(LastPaste.surface(bundleID: "company.thebrowser.Browser", domClasses: ["xterm-helper-textarea"], labels: [], role: "AXTextArea"), .terminal)
    }

    func testUndoStepsBackOnePasteAtATime() {
        // Three dictations: each undo removes the newest, down to nothing.
        var states: [[String]] = [[], ["One. "], ["One. ", "Two. "], ["One. ", "Two. ", "Three."]]
        XCTAssertEqual(LastPaste.undoStep(states)?.remove, ["Three."])
        XCTAssertEqual(LastPaste.undoStep(states)?.insert, [])
        states.removeLast(2)
        XCTAssertEqual(LastPaste.undoStep(states)?.remove, ["One. "])
        states.removeLast()
        XCTAssertNil(LastPaste.undoStep(states))
    }

    func testUndoingACommandPutsBackWhatItReplaced() {
        // Two dictations, then a command over both.
        let states: [[String]] = [[], ["one ", "two"], ["One, two."]]
        let step = LastPaste.undoStep(states)
        XCTAssertEqual(step?.remove, ["One, two."])
        XCTAssertEqual(step?.insert, ["one ", "two"])
        // A command over the user's own selection: undo puts the selection
        // back, and stops there (it is the user's text).
        let selection: [[String]] = [["my text"], ["My text."]]
        XCTAssertEqual(LastPaste.undoStep(selection)?.insert, ["my text"])
        XCTAssertNil(LastPaste.undoStep([["my text"]]))
        // A dictation after a command undoes just the dictation.
        XCTAssertEqual(LastPaste.undoStep([[], ["A."], ["A.", " B."]])?.remove, [" B."])
    }

    func testTerminalDeletesBlocksOfShortSingleLinePastes() {
        XCTAssertTrue(LastPaste.terminalCanDelete(["git commit -m \"fix the build\""]))
        // Several dictations, each short: the block can be long.
        XCTAssertTrue(LastPaste.terminalCanDelete(Array(repeating: String(repeating: "a", count: 400), count: 5)))
        XCTAssertFalse(LastPaste.terminalCanDelete(["fine", "one\ntwo"]))
        XCTAssertFalse(LastPaste.terminalCanDelete([String(repeating: "a", count: 501)]))
        XCTAssertFalse(LastPaste.terminalCanDelete(Array(repeating: String(repeating: "a", count: 400), count: 8)))
        XCTAssertFalse(LastPaste.terminalCanDelete([]))
    }

    func testLeadingSpaceBetweenDictations() {
        // The case it's for: one dictation right after another.
        XCTAssertTrue(LastPaste.needsLeadingSpace(before: "First thought.", text: "Second thought."))
        XCTAssertTrue(LastPaste.needsLeadingSpace(before: "and then", text: "we left"))
        XCTAssertTrue(LastPaste.needsLeadingSpace(before: "He said \"hi\"", text: "and left"))
        // Start of the field, or nothing known.
        XCTAssertFalse(LastPaste.needsLeadingSpace(before: nil, text: "Hello"))
        XCTAssertFalse(LastPaste.needsLeadingSpace(before: "", text: "Hello"))
        // Already spaced, or a new line.
        XCTAssertFalse(LastPaste.needsLeadingSpace(before: "Done. ", text: "Next"))
        XCTAssertFalse(LastPaste.needsLeadingSpace(before: "Done.\n", text: "Next"))
        XCTAssertFalse(LastPaste.needsLeadingSpace(before: "Done.", text: " Next"))
        // Opening brackets and quotes; closing punctuation.
        XCTAssertFalse(LastPaste.needsLeadingSpace(before: "(", text: "aside"))
        XCTAssertFalse(LastPaste.needsLeadingSpace(before: "She said \"", text: "hello"))
        XCTAssertFalse(LastPaste.needsLeadingSpace(before: "\"", text: "hello"))
        XCTAssertFalse(LastPaste.needsLeadingSpace(before: "word", text: ", then"))
        XCTAssertFalse(LastPaste.needsLeadingSpace(before: "word", text: "."))
        // Chinese and Japanese aren't spaced.
        XCTAssertFalse(LastPaste.needsLeadingSpace(before: "今日は", text: "晴れです。"))
        XCTAssertFalse(LastPaste.needsLeadingSpace(before: "好的。", text: "Next"))
    }
}
