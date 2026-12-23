import AppKit
import XCTest
@testable import TypeFlow

/// Found by the last full review: each of these went wrong before.
@MainActor
final class FinalReviewTests: XCTestCase {
    private var vault: URL!
    private var oldVault: String?
    private let a = ClaudeSession(pid: 900_011, ttyPath: "/dev/ttys911", cwd: "/tmp/private/app", startTime: 1)
    private let b = ClaudeSession(pid: 900_012, ttyPath: "/dev/ttys912", cwd: "/tmp/other", startTime: 2)
    private let checked = CoachResult(
        intent: "", score: 80, native: "She goes home every day.",
        fixes: [CoachFix(original: "go", correction: "goes", reason: "r", category: "verb-pattern")],
        why: "w", pattern: "p", spanishTransfer: "", model: "gpt-6.1-terra")

    override func setUp() async throws {
        _ = NSApplication.shared
        vault = FileManager.default.temporaryDirectory.appendingPathComponent("TypeFlowTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try Data(#"{"skipCwds":["/tmp/private"]}"#.utf8).write(to: vault.appendingPathComponent("wingman-english.json"))
        oldVault = ProcessInfo.processInfo.environment["WINGMAN_ENGLISH_VAULT"]
        setenv("WINGMAN_ENGLISH_VAULT", vault.path, 1)
    }

    override func tearDown() async throws {
        if let oldVault { setenv("WINGMAN_ENGLISH_VAULT", oldVault, 1) } else { unsetenv("WINGMAN_ENGLISH_VAULT") }
        try? FileManager.default.removeItem(at: vault)
    }

    private func composer(_ onSubmit: @escaping (ComposerSend) -> SendOutcome = { _ in .failed }) -> ComposerWindow {
        let window = ComposerWindow(onSubmit: onSubmit)
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        return window
    }

    /// One edit over `range`, like typing or pasting there.
    private func edit(_ window: ComposerWindow, _ text: String, at range: NSRange? = nil) {
        let all = NSRange(location: 0, length: (window.textView.string as NSString).length)
        window.textView.insertText(text, replacementRange: range ?? all)
    }

    private func pressReturn(_ window: ComposerWindow) {
        window.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    }

    /// The log's lines, as dictionaries.
    private func logged() -> [[String: Any]] {
        let dir = vault.appendingPathComponent("corpus/typeflow")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.flatMap { (try? String(contentsOf: $0, encoding: .utf8))?.split(separator: "\n") ?? [] }
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    // MARK: - The draft that goes out

    func testPastingOverACheckedDraftSendsTheNewText() {
        var sent: [String] = []
        let window = composer { sent.append($0.text); return .failed }
        edit(window, "She go home every day.")
        window.landCheck(checked, draft: "She go home every day.", reply: false, from: "/tmp/other")
        edit(window, "Please deploy the new version tonight.")
        pressReturn(window)
        XCTAssertEqual(sent, ["Please deploy the new version tonight."])
    }

    /// Sharing words doesn't make it the same text.
    func testPastingASimilarTextSendsTheNewText() {
        var sent: [String] = []
        let window = composer { sent.append($0.text); return .failed }
        edit(window, "She go home every day.")
        window.landCheck(checked, draft: "She go home every day.", reply: false, from: nil)
        edit(window, "She go home today.")
        pressReturn(window)
        XCTAssertEqual(sent, ["She go home today."])
    }

    /// Fixing the marked words by hand keeps the correction up.
    func testEditingACheckedDraftKeepsItsCorrection() {
        var sent: [String] = []
        let window = composer { sent.append($0.text); return .failed }
        edit(window, "She go home every day.")
        window.landCheck(checked, draft: "She go home every day.", reply: false, from: "/tmp/other")
        edit(window, "goes", at: NSRange(location: 4, length: 2))
        pressReturn(window)
        XCTAssertEqual(sent, ["She goes home every day."])
    }

    // MARK: - The learning log

    func testADraftFromAnExcludedFolderIsNeverLoggedLater() {
        let window = composer { WingmanEnglishLog.record($0); return .sent }
        window.setSessions([a], targetPID: nil)
        edit(window, "She go home every day.")
        window.landCheck(checked, draft: "She go home every day.", reply: false, from: "/tmp/private/app")
        window.setSessions([], targetPID: nil)   // claude quits...
        window.setSessions([b], targetPID: nil)  // ...and another one, elsewhere, gets the draft
        XCTAssertEqual(window.textView.string, "She go home every day.")
        pressReturn(window)
        XCTAssertEqual(logged().count, 0)
    }

    func testACheckIsLoggedOnceAcrossARestart() {
        let window = composer { WingmanEnglishLog.record($0); return .sent }
        window.setSessions([b], targetPID: nil)
        edit(window, "She go home every day.")
        window.landCheck(checked, draft: "She go home every day.", reply: false, from: "/tmp/other")
        window.setSessions([], targetPID: nil)
        window.setSessions([ClaudeSession(pid: 900_013, ttyPath: "/dev/ttys913", cwd: "/tmp/other", startTime: 3)], targetPID: nil)
        pressReturn(window)
        XCTAssertEqual(logged().map { $0["sent"] as? String }, ["corrected"])
    }

    func testDismissingTheCorrectionStillLogsTheCheck() {
        let window = composer { WingmanEnglishLog.record($0); return .sent }
        window.setSessions([b], targetPID: nil)
        edit(window, "She go home every day.")
        window.landCheck(checked, draft: "She go home every day.", reply: false, from: "/tmp/other")
        window.textView.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        pressReturn(window)
        XCTAssertEqual(logged().map { $0["sent"] as? String }, ["original"])
        XCTAssertEqual(logged().first?["sent_text"] as? String, "She go home every day.")
    }

    // MARK: - Local corrections

    private func locate(_ text: String, _ fixes: [(String, String)]) -> [String] {
        GrammarReviewer.locate(fixes.map { .init(original: $0.0, correction: $0.1, reason: "r") }, in: text).map(\.original)
    }

    func testOverlappingFixesAreNotBothListed() {
        XCTAssertEqual(locate("He run every day.", [("He run", "He runs"), ("run", "runs")]), ["He run"])
    }

    func testANegationIsNeverRemoved() {
        XCTAssertEqual(locate("I don’t agree", [("don’t", "do")]), [])
        XCTAssertEqual(locate("Do not notify them", [("not notify", "notify")]), [])
        XCTAssertEqual(locate("I dont agree", [("dont", "do")]), [])
        XCTAssertEqual(locate("I dont agree", [("dont", "don't")]), ["dont"])
        XCTAssertEqual(locate("I have a notes app", [("a notes", "a note")]), ["a notes"])
    }

    func testVerbAgreementIsNotAPlural() {
        XCTAssertEqual(locate("They works every day", [("works", "work")]), ["works"])
    }

    func testAnAccentedNameDoesNotMakeItSpanish() {
        XCTAssertEqual(DraftLanguage.detect("Please ask José to review the changes tomorrow."), .english)
        XCTAssertEqual(DraftLanguage.detect("¿Puedes hacer merge del pull request?"), .spanish)
        XCTAssertEqual(DraftLanguage.detect("El botón está roto"), .spanish)
        XCTAssertEqual(DraftLanguage.detect("mañana"), .spanish)
    }

    func testIdentifiersAndFileNamesStayAsTyped() {
        let window = composer()
        for (typed, expected) in ["Use i_count ": "Use i_count ", "Open im.png ": "Open im.png ", "Set i=0 ": "Set i=0 ",
                                  "Use i2 ": "Use i2 ", "Use dont_retry ": "Use dont_retry ",
                                  "I dont. ": "I don't. ", "So im, ": "So I'm, ", "And i? ": "And I? ",
                                  "So did i. ": "So did I. ", "Use it, i.e. now ": "Use it, i.e. now "] {
            window.textView.string = ""
            for c in typed { window.textView.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0)) }
            XCTAssertEqual(window.textView.string, expected)
        }
    }

    /// The failed send's Copy counts as a copy, once.
    func testCopyingAFailedSendIsLoggedAsACopy() throws {
        var window: ComposerWindow!
        window = composer { window.showSendFailure($0.text, activate: false); return .failed }
        window.setSessions([b], targetPID: nil)
        edit(window, "She go home every day.")
        window.landCheck(checked, draft: "She go home every day.", reply: false, from: "/tmp/other")
        pressReturn(window)
        let saved = SelectedText.clipboardItems()
        defer { SelectedText.restoreClipboard(saved) }
        window.perform(NSSelectorFromString("copyFailedSend"))
        window.flushUnsentChecks()
        XCTAssertEqual(logged().map { $0["destination"] as? String }, ["clipboard"])
        XCTAssertNil(window.sendFailureShown)
    }

    /// ⌥⌘E while a send still waits for Warp: the selection takes the box after it.
    /// The composer goes away before the selection's turn, so no real check starts.
    func testASelectionWaitsForTheRunningSend() {
        weak var gone: ComposerWindow?
        autoreleasepool {
            var window: ComposerWindow!
            window = composer { _ in
                window.correctSelection("From another app")
                XCTAssertEqual(window.textView.string, "Being sent")
                return .failed
            }
            edit(window, "Being sent")
            pressReturn(window)
            XCTAssertEqual(window.textView.string, "Being sent")
            gone = window
            window = nil
        }
        XCTAssertNil(gone)
    }

    /// Copied after Warp refused it, then sent from another folder: still excluded.
    func testAnExcludedDraftStaysExcludedAfterACopy() {
        var window: ComposerWindow!
        var outcome = SendOutcome.failed
        window = composer {
            if outcome == .failed { window.showSendFailure($0.text, activate: false) } else { WingmanEnglishLog.record($0) }
            return outcome
        }
        window.setSessions([a], targetPID: nil)
        edit(window, "She go home every day.")
        window.landCheck(checked, draft: "She go home every day.", reply: false, from: a.cwd)
        pressReturn(window)
        let saved = SelectedText.clipboardItems()
        defer { SelectedText.restoreClipboard(saved) }
        window.perform(NSSelectorFromString("copyFailedSend"))
        window.setSessions([], targetPID: nil)
        window.setSessions([b], targetPID: nil)
        outcome = .sent
        pressReturn(window)
        XCTAssertEqual(logged().count, 0)
    }

    /// Slightly misaligned boxes: one row, left to right, then the next line.
    func testAScreenshotIsReadRowByRow() {
        let box = { (x: Double, y: Double) in CGRect(x: x, y: y, width: 0.1, height: 0.02) }
        XCTAssertEqual(ScreenText.readingOrder([box(0.6, 0.900), box(0.3, 0.898), box(0.1, 0.896), box(0.1, 0.5)]), [2, 1, 0, 3])
    }

    // MARK: - The coach's CLI

    /// One that ignores being asked to stop, and leaves a child holding its output.
    func testAStubbornCLIIsKilled() async {
        let start = Date()
        let task = Task { try await EnglishCoach().run(
            URL(fileURLWithPath: "/bin/sh"), name: "Test", args: ["-c", "trap '' TERM; sleep 20 & while :; do sleep 0.2; done"],
            stdin: "", cwd: FileManager.default.temporaryDirectory) }
        try? await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        do { _ = try await task.value; XCTFail("not cancelled") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 12)
    }
}
