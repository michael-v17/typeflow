import AppKit
import XCTest
@testable import TypeFlow

/// A Warp that stalls during a send must never paste (and submit) what the user
/// had copied before instead of the prompt.
@MainActor
final class SlowWarpTests: XCTestCase {
    private var pb: NSPasteboard!

    override func setUp() async throws { pb = NSPasteboard(name: .init("typeflow-test-\(UUID().uuidString)")) }
    override func tearDown() async throws { pb.releaseGlobally() }

    private func copy(_ text: String) {
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    // MARK: - Did the text arrive?

    func testPastedOnlyWhenTheTextIsThere() {
        XCTAssertTrue(RichInputCheck.pasted("Fix the bug", before: "", after: "Fix the bug"))
        XCTAssertFalse(RichInputCheck.pasted("Fix the bug", before: "", after: ""))
        XCTAssertFalse(RichInputCheck.pasted("Fix the bug", before: "", after: "my old clipboard"))
        XCTAssertFalse(RichInputCheck.pasted("Fix the bug", before: "", after: "Fix the")) // still arriving
    }

    func testPastedIgnoresHowSpacesAndLinesAreShown() {
        XCTAssertTrue(RichInputCheck.pasted("One\n\n\tTwo  ¿qué?", before: "", after: " One\nTwo ¿qué?\n"))
    }

    func testTextAlreadyInTheEditorIsNoProof() {
        XCTAssertFalse(RichInputCheck.pasted("Go on", before: "Go on", after: "Go on"))
        XCTAssertTrue(RichInputCheck.pasted("Go on", before: "Go on", after: "Go onGo on"))
    }

    // MARK: - Waiting

    func testAFreezeDoesNotUseUpTheTimeout() {
        let start = Date()
        let answer = RichInputCheck.wait(timeout: 0.1, frozenLimit: 3) {
            Date().timeIntervalSince(start) > 0.4 ? .yes : .noAnswer
        }
        XCTAssertEqual(answer, .yes)
    }

    func testGivesUpOnceWarpAnswersWithoutTheText() {
        let start = Date()
        XCTAssertEqual(RichInputCheck.wait(timeout: 0.1, frozenLimit: 5) { .notYet }, .notYet)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func testAFreezeEndsTheWaitAtItsLimit() {
        XCTAssertEqual(RichInputCheck.wait(timeout: 5, frozenLimit: 0.2) { .noAnswer }, .noAnswer)
    }

    // MARK: - The clipboard

    func testClipboardComesBack() {
        copy("old")
        let borrowed = WarpInjector.Borrowed("prompt", on: pb)
        XCTAssertEqual(pb.string(forType: .string), "prompt")
        borrowed.giveBack()
        XCTAssertEqual(pb.string(forType: .string), "old")
    }

    func testSomethingNewerIsNotOverwritten() {
        copy("old")
        let borrowed = WarpInjector.Borrowed("prompt", on: pb)
        copy("newer")
        borrowed.giveBack()
        XCTAssertEqual(pb.string(forType: .string), "newer")
    }

    /// The second send finds the first prompt on the clipboard, not the user's text.
    func testSendingAgainAfterAStallStillRestoresTheOriginal() {
        copy("old")
        let first = WarpInjector.Borrowed("prompt 1", on: pb)
        first.keepForLater()
        let second = WarpInjector.Borrowed("prompt 2", on: pb)
        first.giveBack() // the stalled send's late restore changes nothing now
        XCTAssertEqual(pb.string(forType: .string), "prompt 2")
        second.giveBack()
        XCTAssertEqual(pb.string(forType: .string), "old")
    }

    // MARK: - What the composer says

    func testAStoppedSendKeepsTheTextWithoutAnAlert() {
        typealias E = WarpInjector.InjectError
        for error in [E.warpNotResponding, .pasteNotConfirmed, .richInputNotOpened] {
            XCTAssertTrue(error.showsInFooter)
        }
        XCTAssertFalse(E.warpNotRunning.showsInFooter)
        XCTAssertEqual(String(describing: E.pasteNotConfirmed), "Not submitted — check Warp's input")
    }
}
