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

    // MARK: - Did Warp take the text?

    private func taken(read: @escaping () -> Bool, answers: @escaping () -> Bool, limit: TimeInterval = 1.5) -> Bool {
        let watch = WarpInjector.PasteWatch(wasRead: read, answers: answers)
        return RichInputCheck.wait(timeout: 0.3, frozenLimit: limit, every: 0.01, watch.ask) == .yes
    }

    func testTakenOnceReadByAnAnsweringWarp() {
        XCTAssertTrue(taken(read: { true }, answers: { true }))
    }

    /// A clipboard manager read the text while Warp was frozen.
    func testAReadDuringAFreezeIsNoProof() {
        XCTAssertFalse(taken(read: { true }, answers: { false }, limit: 0.4))
        let start = Date()
        XCTAssertTrue(taken(read: { true }, answers: { Date().timeIntervalSince(start) > 0.5 }))
        XCTAssertGreaterThan(Date().timeIntervalSince(start), 0.5)
    }

    func testNotTakenWhileNobodyReadsIt() {
        XCTAssertFalse(taken(read: { false }, answers: { true }))
    }

    /// Two processes, like the real thing: the read is noticed, and gets the text.
    func testAReadByAnotherAppIsNoticed() throws {
        let borrowed = WarpInjector.Borrowed("¿qué tal? 👍🏽\nline 2", on: pb)
        XCTAssertFalse(borrowed.wasRead)
        let p = Process(), out = Pipe()
        p.standardOutput = out
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-l", "JavaScript", "-e",
                       "ObjC.import('AppKit'); $.NSPasteboard.pasteboardWithName('\(pb.name.rawValue)').stringForType('public.utf8-plain-text').js"]
        try p.run()
        let deadline = Date().addingTimeInterval(10)
        while p.isRunning, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(borrowed.wasRead)
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(text.trimmingCharacters(in: .newlines), "¿qué tal? 👍🏽\nline 2")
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
        let start = Date()
        XCTAssertEqual(RichInputCheck.wait(timeout: 5, frozenLimit: 0.2) { .noAnswer }, .noAnswer)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 0.2)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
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
        XCTAssertTrue(borrowed.isOurs)
        copy("newer")
        XCTAssertFalse(borrowed.isOurs) // so the send stops: Warp may have pasted this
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
