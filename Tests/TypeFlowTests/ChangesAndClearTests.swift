import AppKit
import XCTest
@testable import TypeFlow

/// Each change shows the writer's words next to the right ones, and Clear empties
/// the composer without losing the text for good.
@MainActor
final class ChangesAndClearTests: XCTestCase {
    private var window: ComposerWindow!
    private var before = false
    private let draft = "Good, but I have a question. This kind of theft could be or could serve as something that could be included then in documentation as proof that the system has been tested or has been under a testing process.\n\nAnd some days ago I noticed that there is a concept which is called evaluation driven development. It's somehow like test-driven development, but the focus is on evaluations. So what are your thoughts in relation to this concept?"
    private lazy var result = CoachResult(
        intent: "Ask whether this kind of test could document that the system was tested.", score: 76,
        native: "Good, but I have a question. Could this kind of test be included in the documentation as proof that the system has been tested or has gone through a testing process? A few days ago, I came across a concept called evaluation-driven development. It's kind of like test-driven development, but the focus is on evaluations. What are your thoughts on this concept?",
        fixes: [
            CoachFix(original: "theft", correction: "test", reason: "Likely intended word", category: "unclassified"),
            CoachFix(original: "could be or could serve as something that could be included then in documentation",
                     correction: "be included in the documentation", reason: "Use a direct construction",
                     category: "noun-phrase-structure"),
            CoachFix(original: "has been under a testing process", correction: "has gone through a testing process",
                     reason: "Use a natural collocation", category: "preposition-choice"),
            CoachFix(original: "some days ago", correction: "a few days ago", reason: "More natural time expression",
                     category: "register-and-discourse"),
            CoachFix(original: "thoughts in relation to", correction: "thoughts on", reason: "More idiomatic preposition",
                     category: "preposition-choice"),
        ],
        why: "English usually favors a direct verb such as \"include\" over a longer construction.",
        pattern: "Could this be included in the documentation as proof that …?", spanishTransfer: "",
        model: "gpt-6.1-terra")

    override func setUp() async throws {
        _ = NSApplication.shared
        window = ComposerWindow { _ in .failed }
        before = window.sideExplanations
        window.setFrame(NSRect(x: -10_000, y: -10_000, width: 1500, height: window.frame.height), display: false)
    }

    override func tearDown() async throws {
        window.sideExplanations = before
        window = nil
    }

    private func labels(in view: NSView) -> [NSTextField] {
        view.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? labels(in: $0) }
    }

    private func change(_ start: String) throws -> NSAttributedString {
        try XCTUnwrap(labels(in: window.contentView!).map(\.attributedStringValue)
            .first { $0.string.hasPrefix("●\t" + start) })
    }

    func testAChangeColorsOnlyTheWordsThatDiffer() {
        let s = TrackChanges.beforeAfter("has been under a testing process", "has gone through a testing process", size: 12)
        XCTAssertEqual(s.string, "has been under a testing process  →  has gone through a testing process")
        func color(_ word: String) -> NSColor? {
            s.attribute(.foregroundColor, at: (s.string as NSString).range(of: word).location, effectiveRange: nil) as? NSColor
        }
        XCTAssertEqual(color("been under"), TrackChanges.wrongColor)
        XCTAssertEqual(color("gone through"), .systemGreen)
        XCTAssertEqual(color("testing"), .labelColor) // as readable as the rest; only the why is gray
        XCTAssertNil(s.attribute(.strikethroughStyle, at: 4, effectiveRange: nil))
        XCTAssertEqual(TrackChanges.beforeAfter("then", "", size: 12).string, "then  →  remove it")
        XCTAssertEqual(TrackChanges.beforeAfter("theft", "test", size: 12).string, "theft  →  test")
    }

    func testAnAccentTypedAsItsOwnCharacterIsNotAChange() throws {
        let sides = try XCTUnwrap(TrackChanges.sides(from: "cafe\u{301} are ❤️ok", to: "café is ❤️ok", size: 12))
        for (side, word, color) in [(sides.mine, "caf", NSColor.labelColor), (sides.mine, "are", TrackChanges.wrongColor),
                                    (sides.corrected, "caf", .labelColor), (sides.corrected, "is", .systemGreen),
                                    (sides.corrected, "ok", .labelColor)] {
            let at = (side.string as NSString).range(of: word).location
            XCTAssertEqual(side.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor, color, word)
        }
    }

    /// A failed send's Copy button holds that draft's text: it goes when the draft does.
    func testAFailedSendsCopyDoesNotOutliveItsDraft() {
        let a = ClaudeSession(pid: 900_001, ttyPath: "/dev/ttys901", cwd: "/tmp/a", startTime: 1)
        let b = ClaudeSession(pid: 900_002, ttyPath: "/dev/ttys902", cwd: "/tmp/b", startTime: 2)
        window.setSessions([a], targetPID: nil)
        window.textView.insertText("from session a", replacementRange: NSRange(location: 0, length: 0))
        window.showSendFailure("from session a", activate: false)
        XCTAssertNotNil(window.sendFailureShown)
        window.setSessions([a, b], targetPID: nil) // a new session takes the box
        XCTAssertEqual(window.textView.string, "")
        XCTAssertNil(window.sendFailureShown)
        window.textView.undoManager?.undo()
        XCTAssertEqual(window.textView.string, "")
    }

    func testALongChangeMovesTheCorrectionToItsOwnLine() {
        XCTAssertEqual(TrackChanges.beforeAfter("some days ago", "a few days ago", size: 12, width: 60).string,
                       "some days ago\n→  a few days ago")
    }

    func testSpacingAndLineBreaksStayAsWritten() throws {
        let spaced = TrackChanges.beforeAfter("Hello , world", "Hello, world", size: 12)
        XCTAssertEqual(spaced.string, "Hello , world  →  Hello, world")
        XCTAssertEqual(spaced.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, TrackChanges.wrongColor)
        let sides = try XCTUnwrap(TrackChanges.sides(from: "Fix App.swift.\n\nThen push", to: "Fix App.swift.\n\nThen, push it.", size: 13))
        XCTAssertEqual(sides.corrected.string, "Fix App.swift.\n\nThen, push it.")
        XCTAssertEqual(sides.mine.string, "Fix App.swift.\n\nThen push")
        let added = (sides.corrected.string as NSString).range(of: "it").location
        XCTAssertEqual(sides.corrected.attribute(.foregroundColor, at: added, effectiveRange: nil) as? NSColor, .systemGreen)
    }

    func testTheRightColumnShowsBothVersionsWithTheReasonBelow() throws {
        window.sideExplanations = true
        window.showCoachResult(result, draft: draft)
        XCTAssertTrue(try change("theft").string.hasPrefix("●\ttheft  →  test\nLikely intended word"))
        XCTAssertTrue(try change("thoughts").string.contains("thoughts in relation to  →  thoughts on\n"))
        snapshot("changes-1500")
        window.setFrame(NSRect(x: -10_000, y: -10_000, width: 760, height: window.frame.height), display: false)
        window.showCoachResult(result, draft: draft)
        snapshot("changes-760")
    }

    func testOneColumnKeepsEachChangeOnOneLine() throws {
        window.sideExplanations = false
        window.showCoachResult(result, draft: draft)
        XCTAssertTrue(try change("theft").string.hasPrefix("●\ttheft  →  test    Likely intended word"))
        snapshot("changes-one-column")
    }

    func testClearEmptiesEverythingAndUndoBringsTheTextBack() {
        XCTAssertTrue(window.clearButton.isHidden)
        let empty = window.frame.height
        window.sideExplanations = true
        window.showCoachResult(result, draft: draft)
        XCTAssertFalse(window.clearButton.isHidden)

        window.clearByHand()
        XCTAssertEqual(window.textView.string, "")
        XCTAssertNil(window.coachColumns.side)
        XCTAssertTrue(window.clearButton.isHidden)
        XCTAssertEqual(window.frame.height, empty, accuracy: 1)

        window.textView.undoManager?.undo()
        XCTAssertEqual(window.textView.string, draft)
        XCTAssertFalse(window.clearButton.isHidden)
    }

    /// ⌘Z after another draft took the box must not bring the old one into it.
    func testUndoNeverCrossesIntoAnotherDraft() {
        window.textView.insertText("the first draft", replacementRange: NSRange(location: 0, length: 0))
        window.clearByHand()
        window.clear() // what a send does: the box moves on to the next draft
        window.textView.undoManager?.undo()
        XCTAssertEqual(window.textView.string, "")
        window.textView.insertText("next", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(window.textView.undoManager?.canUndo, true)
    }

    func testTheButtonFollowsTyping() {
        window.textView.insertText("hi", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertFalse(window.clearButton.isHidden)
        window.textView.insertText("", replacementRange: NSRange(location: 0, length: 2))
        XCTAssertTrue(window.clearButton.isHidden)
    }

    func testTheHeaderFitsTheNarrowestWindow() {
        window.textView.insertText("hi", replacementRange: NSRange(location: 0, length: 0))
        window.setFrame(NSRect(x: -10_000, y: -10_000, width: 560, height: window.frame.height), display: false)
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(window.frame.width, 560)
        XCTAssertGreaterThan(window.clearButton.convert(window.clearButton.bounds, to: nil).minX, 60)
        snapshot("header-560")
    }

    /// `TYPEFLOW_SNAPSHOTS=<dir>` saves what the window draws, off screen.
    private func snapshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["TYPEFLOW_SNAPSHOTS"], let view = window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        window.appearance = NSAppearance(named: .darkAqua)
        view.layoutSubtreeIfNeeded()
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }
}
