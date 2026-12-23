import AppKit
import XCTest
@testable import TypeFlow

/// The coach's CLI can quit, hang or be cancelled at any point; TypeFlow goes on.
@MainActor
final class CoachProcessTests: XCTestCase {
    private let tmp = FileManager.default.temporaryDirectory
    private func sh(_ script: String, stdin: String = "") async throws -> (status: Int32, stdout: String, stderr: String) {
        try await EnglishCoach().run(URL(fileURLWithPath: "/bin/sh"), name: "Test", args: ["-c", script], stdin: stdin, cwd: tmp)
    }

    func testABigInputArrivesWhole() async throws {
        let r = try await sh("wc -c", stdin: String(repeating: "x", count: 2_000_000))
        XCTAssertEqual(r.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "2000000")
    }

    /// Used to end the app with SIGPIPE.
    func testACLIThatQuitsWithoutReadingItsInput() async throws {
        let r = try await sh("exit 3", stdin: String(repeating: "x", count: 2_000_000))
        XCTAssertEqual(r.status, 3)
    }

    /// Used to look like a cancel, which left the spinner on.
    func testACLIThatCrashesIsAFailure() async {
        do {
            _ = try await sh("kill -9 $$")
            XCTFail("no error")
        } catch {
            XCTAssertFalse(error is CancellationError)
            XCTAssertEqual(error.localizedDescription, "Test stopped unexpectedly — try again.")
        }
    }

    /// Used to end the app: a process that hasn't started can't be terminated.
    func testCancellingBeforeAndDuringARun() async {
        for delay in [0, 200_000_000] as [UInt64] {
            let task = Task { try await self.sh("sleep 5") }
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            task.cancel()
            do { _ = try await task.value; XCTFail("not cancelled") } catch { XCTAssertTrue(error is CancellationError) }
        }
    }

    func testAnInterruptedChecksFilesAreRemoved() throws {
        let dir = tmp.appendingPathComponent("TypeFlowTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["message-1.png", "last-1.json", "coach.md", "schema.json"] {
            try Data().write(to: dir.appendingPathComponent(name))
        }
        EnglishCoach.removeLeftovers(in: dir)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(), ["coach.md", "schema.json"])
    }

    func testTheClipboardComesBackWithEveryType() {
        let pb = NSPasteboard(name: NSPasteboard.Name("TypeFlowTests-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        let item = NSPasteboardItem()
        item.setString("text", forType: .string)
        item.setData(Data([1, 2, 3]), forType: .png)
        pb.clearContents(); pb.writeObjects([item])
        let saved = SelectedText.clipboardItems(pb)
        pb.clearContents(); pb.setString("the prompt", forType: .string)
        SelectedText.restoreClipboard(saved, to: pb)
        XCTAssertEqual(pb.string(forType: .string), "text")
        XCTAssertEqual(pb.data(forType: .png), Data([1, 2, 3]))
    }

    func testTheMostImportantFixesComeFirst() {
        let fixes = zip(1..., ["low", "medium", "high", "medium", nil, "high"]).map {
            CoachFix(original: "\($0)", correction: "x", reason: "", category: "unclassified", weight: $1)
        }
        let ranked = EnglishCoach.ranked(fixes)
        XCTAssertEqual(ranked.map(\.original), ["3", "6", "2", "4", "5", "1"]) // the draft's order within a weight
        XCTAssertTrue(ranked.allSatisfy { $0.weight == nil }) // never logged
        XCTAssertEqual(EnglishCoach.ranked(fixes + fixes + fixes).count, EnglishCoach.maxFixes)
    }

    func testACopyFromAnExcludedFolderIsNotLogged() throws {
        let vault = tmp.appendingPathComponent("TypeFlowTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try Data(#"{"skipCwds":["/tmp/private"]}"#.utf8).write(to: vault.appendingPathComponent("wingman-english.json"))
        let old = ProcessInfo.processInfo.environment["WINGMAN_ENGLISH_VAULT"]
        setenv("WINGMAN_ENGLISH_VAULT", vault.path, 1)
        defer {
            if let old { setenv("WINGMAN_ENGLISH_VAULT", old, 1) } else { unsetenv("WINGMAN_ENGLISH_VAULT") }
            try? FileManager.default.removeItem(at: vault)
        }
        let result = CoachResult(intent: "", score: 80, native: "Hi.", fixes: Array(repeating: CoachFix(original: "hi", correction: "Hi", reason: "", category: "unclassified"), count: 9), why: "", pattern: "", spanishTransfer: "")
        let copy = ComposerSend(text: "Hi.", draft: "hi", dictated: false, coach: result, corrected: true,
                                cwd: nil, destination: .clipboard)
        let log = vault.appendingPathComponent("corpus/typeflow").path
        WingmanEnglishLog.record(copy, from: "/tmp/private/app")
        XCTAssertFalse(FileManager.default.fileExists(atPath: log))
        WingmanEnglishLog.record(copy, from: "/tmp/other")
        XCTAssertTrue(FileManager.default.fileExists(atPath: log))
        // Only the top fixes are kept, so the weekly counts stay comparable.
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: log).first)
        let text = try String(contentsOfFile: log + "/" + file, encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "\"original\"").count - 1, WingmanEnglishLog.loggedFixes)
    }
}
