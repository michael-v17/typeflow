import AppKit
import XCTest
@testable import TypeFlow

/// "Explanations on the right": the draft and the corrected text on the left, the
/// changes and the tip in a column beside them.
@MainActor
final class SideExplanationsTests: XCTestCase {
    private var window: ComposerWindow!
    private var before = false
    private let draft = "This is a test I want to know If it could be possible to make a  dual view because I like to open typeflow under terminal"
    private lazy var result = CoachResult(
        intent: "Ask whether a dual view is possible so TypeFlow can be opened below the terminal.", score: 79,
        native: "This is a test. I want to know if it would be possible to create a dual view because I'd like to open TypeFlow below the terminal.",
        fixes: [
            CoachFix(original: "test I", correction: "test. I", reason: "Separate the sentences",
                     category: "mechanics-punctuation-and-capitalization"),
            CoachFix(original: "If it could be possible", correction: "if it would be possible",
                     reason: "Natural conditional phrasing", category: "verb-patterns"),
            CoachFix(original: "make a dual view", correction: "create a dual view",
                     reason: "More natural verb choice", category: "register-and-flow"),
            CoachFix(original: "I like to open", correction: "I'd like to open",
                     reason: "Express a specific preference", category: "verb-tenses"),
        ],
        why: "Use \"would be possible\" for a hypothetical request and \"I'd like to\" to express what you want to do.",
        pattern: "I'd like to open X below Y.", spanishTransfer: "")

    override func setUp() async throws {
        _ = NSApplication.shared
        window = ComposerWindow { _ in .failed }
        before = window.sideExplanations
    }

    override func tearDown() async throws {
        window.sideExplanations = before
        window = nil
    }

    private func show(split: Bool, width: CGFloat) {
        window.sideExplanations = split
        window.setFrame(NSRect(x: -10_000, y: -10_000, width: width, height: window.frame.height), display: false)
        window.showCoachResult(result, draft: draft)
    }

    func testOffKeepsOneFullWidthColumn() {
        show(split: false, width: 1500)
        XCTAssertNil(window.coachColumns.side)
        XCTAssertEqual(window.coachColumns.main.width, 1460, accuracy: 1)
    }

    func testOnPutsExplanationsBesideTheDraftAndSavesHeight() throws {
        show(split: false, width: 1500)
        let stacked = window.frame.height
        show(split: true, width: 1500)
        let c = window.coachColumns
        let side = try XCTUnwrap(c.side)
        XCTAssertGreaterThan(side.minX, c.main.maxX)
        XCTAssertGreaterThan(side.minX, c.text.maxX)
        XCTAssertEqual(side.maxY, c.text.maxY, accuracy: 10) // starts beside the draft, not under it
        XCTAssertEqual(side.maxX, 1480, accuracy: 1)
        XCTAssertLessThan(window.frame.height, stacked - 60)
        XCTAssertEqual(window.frame.width, 1500)
        snapshot("split-1500")
    }

    func testDefaultWidthSplitsAndNarrowerDoesNot() {
        show(split: true, width: 760)
        XCTAssertNotNil(window.coachColumns.side)
        snapshot("split-760")
        show(split: true, width: 600)
        XCTAssertNil(window.coachColumns.side)
        XCTAssertEqual(window.frame.width, 600)
    }

    /// The window's height is the taller column's, whatever the draft grows to,
    /// and its top edge stays put.
    func testEditingWithTheColumnOpenKeepsEverythingInView() throws {
        show(split: true, width: 1500)
        let top = window.frame.maxY
        for _ in 0..<6 {
            window.textView.insertText(String(repeating: "more words here ", count: 12),
                                       replacementRange: NSRange(location: 0, length: 0))
            let c = window.coachColumns
            let side = try XCTUnwrap(c.side)
            XCTAssertEqual(side.minY, c.main.minY, accuracy: 1)
            XCTAssertEqual(side.maxY, c.text.maxY, accuracy: 10)
            XCTAssertGreaterThan(c.main.height, 80) // the corrected text is never squeezed out
            XCTAssertEqual(window.frame.maxY, top, accuracy: 1)
        }
    }

    func testCleanDraftAndClosingUseTheFullWidthAgain() {
        window.setFrame(NSRect(x: -10_000, y: -10_000, width: 1500, height: window.frame.height), display: false)
        let empty = window.frame.height
        show(split: true, width: 1500)
        window.clear()
        XCTAssertNil(window.coachColumns.side)
        XCTAssertEqual(window.coachColumns.text.width, 1460, accuracy: 1)
        XCTAssertEqual(window.frame.height, empty, accuracy: 1)

        window.showCoachResult(CoachResult(intent: "", score: 100, native: "All good.", fixes: [], why: "",
                                           pattern: "", spanishTransfer: ""), draft: "All good.")
        XCTAssertNil(window.coachColumns.side)
    }

    private func changeList(in view: NSView) -> NestedScrollView? {
        (view as? NestedScrollView) ?? view.subviews.lazy.compactMap { self.changeList(in: $0) }.first
    }

    /// Past five changes the list scrolls in place, in one column or two.
    func testManyChangesScrollAndTheLessonStaysBelow() throws {
        let few = result
        show(split: true, width: 1500)
        XCTAssertNil(changeList(in: window.contentView!)) // four fit
        for split in [true, false] {
            result.fixes = (0..<5).map { few.fixes[$0 % 4] }
            show(split: split, width: 1500)
            XCTAssertNil(changeList(in: window.contentView!))
            let fiveHigh = window.frame.height
            result.fixes = (0..<12).map { few.fixes[$0 % 4] }
            show(split: split, width: 1500)
            let list = try XCTUnwrap(changeList(in: window.contentView!))
            if split { // the list doesn't widen its column
                XCTAssertEqual(try XCTUnwrap(window.coachColumns.side).width, floor(1460 * 0.42), accuracy: 1)
            }
            let column = try XCTUnwrap(list.superview?.enclosingScrollView)
            XCTAssertLessThanOrEqual(column.documentView!.frame.height, column.contentView.bounds.height + 1) // only the list scrolls
            XCTAssertLessThanOrEqual(list.documentView!.subviews[0].subviews.map(\.frame.maxX).max()!, list.contentView.bounds.width + 1)
            XCTAssertEqual((list.documentView as? FlippedView)?.subviews.first?.subviews.count, 12)
            XCTAssertGreaterThan(list.documentView!.frame.height, list.frame.height * 1.8)
            XCTAssertLessThan(window.frame.height, fiveHigh + 40) // about half a row more
            // Moved directly: a window that isn't on screen ignores scroll events.
            list.contentView.scroll(to: NSPoint(x: 0, y: list.documentView!.frame.height - list.contentView.bounds.height))
            snapshot(split ? "changes-12-split-scrolled" : "changes-12-stacked-scrolled")
            list.documentView?.scroll(.zero)
            snapshot(split ? "changes-12-split" : "changes-12-stacked")
        }
        result = few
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
