import XCTest
@testable import TypeFlow

/// A tmux send goes to one exact pane, so it needs proof that the pane is in
/// front; a doubt means copy, never a guess and never ⌃G (it opens vi there).
final class TmuxRouteTests: XCTestCase {
    private let folder = "/Users/me/dev-director"
    private lazy var inTmux = ClaudeSession(pid: 1, ttyPath: "/dev/ttys042", cwd: folder, startTime: 1)
    private lazy var plain = ClaudeSession(pid: 2, ttyPath: "/dev/ttys031", cwd: folder, startTime: 2)

    private func client(_ pane: String = "%0", tty: String = "/dev/ttys042",
                        title: String? = "dev:0:claude - \"✳ Cards\" ") -> TmuxSender.Client {
        .init(paneID: pane, paneTTY: tty, title: title, cwd: folder)
    }

    private func route(_ title: String?, cwd: String?, _ clients: [TmuxSender.Client],
                       _ sessions: [ClaudeSession]) -> TmuxSender.Route {
        TmuxSender.route(windowTitle: title, tabCwd: cwd, clients: clients,
                         paneTTYs: ["/dev/ttys042", "/dev/ttys050"], sessions: sessions)
    }

    func testNoTmuxUsesRichInput() {
        XCTAssertEqual(route("✳ Cards", cwd: folder, [], [plain]), .richInput)
    }

    func testMatchingTitleSendsToThePaneEvenWithAnotherSpinner() {
        XCTAssertEqual(route("dev:0:claude - \"⠂ Cards\"", cwd: folder, [client()], [inTmux, plain]), .pane("%0"))
        XCTAssertEqual(route("dev:0:claude - \"✳ Cards\"", cwd: nil, [client()], [inTmux]), .pane("%0"))
    }

    func testTmuxPaneWithoutClaudeIsUnclear() {
        XCTAssertEqual(route("dev:0:claude - \"✳ Cards\"", cwd: folder, [client(tty: "/dev/ttys050")], [inTmux]), .unclear)
    }

    func testSameTitleOnTwoPanesIsUnclear() {
        XCTAssertEqual(route("dev:0:claude - \"✳ Cards\"", cwd: folder,
                             [client(), client("%1", tty: "/dev/ttys050")], [inTmux]), .unclear)
    }

    func testTabInAnotherFolderUsesRichInput() {
        XCTAssertEqual(route("✳ Other", cwd: "/Users/me/other", [client()], [inTmux]), .richInput)
    }

    func testOrdinaryClaudeTabInTheSameFolderUsesRichInput() {
        XCTAssertEqual(route("✳ Something", cwd: folder, [client()], [inTmux, plain]), .richInput)
    }

    func testSameFolderWithoutProofIsUnclear() {
        XCTAssertEqual(route("✳ Something", cwd: folder.uppercased(), [client()], [inTmux]), .unclear)
        XCTAssertEqual(route("✳ Something", cwd: folder, [client(title: nil)], [inTmux, plain]), .unclear)
        XCTAssertEqual(route(nil, cwd: folder, [client()], [inTmux, plain]), .unclear)
    }

    func testParsesWarpClientsOnly() {
        let line = "61915|%0|/dev/ttys042|1|Warp(v0.2026)|dev:0:claude - \"a | b\" "
        XCTAssertEqual(TmuxSender.parseClient(line) { _ in "/x" },
                       .init(paneID: "%0", paneTTY: "/dev/ttys042", title: "dev:0:claude - \"a | b\" ", cwd: "/x"))
        XCTAssertNil(TmuxSender.parseClient(line.replacingOccurrences(of: "|1|", with: "|0|")) { _ in nil }?.title)
        XCTAssertNil(TmuxSender.parseClient(line.replacingOccurrences(of: "Warp(", with: "iTerm2(")) { _ in nil })
        XCTAssertNil(TmuxSender.parseClient("garbage") { _ in nil })
    }
}

/// Real delivery, on a throwaway tmux server of its own (`-L`), never the user's.
final class TmuxDeliveryTests: XCTestCase {
    private let server = ["-L", "typeflow-test-\(getpid())", "-f", "/dev/null"]
    private var file: URL!

    override func setUpWithError() throws {
        try XCTSkipIf(TmuxSender.run(["-V"]) == nil, "tmux is not installed")
        file = FileManager.default.temporaryDirectory.appendingPathComponent("typeflow-\(UUID().uuidString)")
    }

    override func tearDown() {
        TmuxSender.run(server + ["kill-server"])
        if let file { try? FileManager.default.removeItem(at: file) }
    }

    func testArrivesWholeAndSubmitsFromCopyMode() throws {
        let long = String(repeating: "largo ", count: 400)
        let prompt = "¿Está bien? \"quotes\" $HOME `x`; ✅\nsecond line\n\(long)"
        // Raw tty + bracketed paste on, like claude's input; records every byte.
        let reader = "stty raw -echo; printf '\\033[?2004h'; exec cat > '\(file.path)'"
        XCTAssertNotNil(TmuxSender.run(server + ["new-session", "-d", "-s", "t", reader]))
        usleep(500_000)
        TmuxSender.run(server + ["copy-mode", "-t", "t"])

        XCTAssertTrue(TmuxSender.send(prompt, to: "t", server: server))
        usleep(300_000)
        let got = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        XCTAssertEqual(got, "\u{1B}[200~\(prompt)\u{1B}[201~\r")
        XCTAssertEqual(TmuxSender.run(server + ["list-buffers"]), "") // nothing left behind
    }

    func testMissingPaneFails() {
        XCTAssertNotNil(TmuxSender.run(server + ["new-session", "-d", "-s", "t", "cat"]))
        XCTAssertFalse(TmuxSender.send("hello", to: "%99", server: server))
    }
}
