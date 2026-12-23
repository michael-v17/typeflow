import AppKit
import XCTest
@testable import TypeFlow

/// The writer's text never disappears or changes behind their back.
@MainActor
final class DraftSafetyTests: XCTestCase {
    private let a = ClaudeSession(pid: 900_001, ttyPath: "/dev/ttys901", cwd: "/tmp/a", startTime: 1)
    private let b = ClaudeSession(pid: 900_002, ttyPath: "/dev/ttys902", cwd: "/tmp/b", startTime: 2)

    private func composer(_ onSubmit: @escaping (ComposerSend) -> SendOutcome = { _ in .failed }) -> ComposerWindow {
        _ = NSApplication.shared
        let window = ComposerWindow(onSubmit: onSubmit)
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        return window
    }

    private func write(_ text: String, in window: ComposerWindow) {
        window.textView.insertText(text, replacementRange: NSRange(location: 0, length: 0))
    }

    func testADraftWrittenBeforeClaudeStartsGoesToItsSession() {
        let window = composer()
        window.setSessions([], targetPID: nil)
        write("Written first", in: window)
        window.setSessions([a], targetPID: nil)
        XCTAssertEqual(window.textView.string, "Written first")
        // It's that session's draft now: another one starts empty.
        window.setSessions([a, b], targetPID: nil)
        XCTAssertEqual(window.textView.string, "")
    }

    func testADraftSurvivesRestartingClaude() {
        let window = composer()
        window.setSessions([a], targetPID: nil)
        write("Half written", in: window)
        window.setSessions([], targetPID: nil)
        window.setSessions([b], targetPID: nil)
        XCTAssertEqual(window.textView.string, "Half written")
    }

    /// The send waits for Warp in the run loop, where a session change can land.
    func testNoOtherDraftTakesTheBoxDuringASend() {
        var window: ComposerWindow!
        var during: String?
        window = composer { [a, b] _ in
            window.setSessions([a, b], targetPID: nil)
            during = window.textView.string
            return .failed
        }
        window.setSessions([a], targetPID: nil)
        write("Being sent", in: window)
        window.textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(during, "Being sent")
        XCTAssertEqual(window.textView.string, "Being sent")
    }

    func testFlagsAndIdentifiersStayAsTyped() {
        let window = composer()
        window.makeFirstResponder(window.textView)
        for (typed, expected) in ["Run grep -i ": "Run grep -i ", "Open src/i ": "Open src/i ", "Set x_i ": "Set x_i ",
                                  "So i ": "So I ", "Yes (i ": "Yes (I ", "Yes, \"dont ": "Yes, \"don't "] {
            window.textView.string = ""
            for c in typed {
                window.textView.keyDown(with: NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, characters: String(c), charactersIgnoringModifiers: String(c), isARepeat: false, keyCode: 0)!)
            }
            XCTAssertEqual(window.textView.string, expected)
        }
    }
}
