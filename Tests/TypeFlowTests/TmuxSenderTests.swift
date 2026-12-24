import XCTest
@testable import TypeFlow

/// A tmux send goes to one exact pane, so it needs proof that the pane is in
/// front; a doubt means copy, never a guess and never ⌃G (it opens vi there).
final class TmuxRouteTests: XCTestCase {
    private let folder = "/Users/me/dev-director"
    private let title = "dev:0:claude - \"✳ Cards\" "
    private lazy var inTmux = ClaudeSession(pid: 1, ttyPath: "/dev/ttys042", cwd: "/Users/me/app", startTime: 1)
    private lazy var plain = ClaudeSession(pid: 2, ttyPath: "/dev/ttys031", cwd: folder, startTime: 2)

    private func client(_ pane: String = "%0", tty: String = "/dev/ttys042", title: String?,
                        name: String = "dev", cwd: String? = "/Users/me/dev-director") -> TmuxSender.Client {
        .init(paneID: pane, paneTTY: tty, title: title, sessionName: name, paneTitle: "✳ Cards", cwd: cwd)
    }

    private func route(_ shown: String?, cwd: String?, _ clients: [TmuxSender.Client], _ sessions: [ClaudeSession],
                       foreground: Bool = true) -> TmuxSender.Route {
        TmuxSender.route(windowTitle: shown, tabCwd: cwd, clients: clients,
                         paneTTYs: ["/dev/ttys042", "/dev/ttys050"], sessions: sessions,
                         isForeground: { _ in foreground })
    }

    func testNoTmuxUsesRichInput() {
        XCTAssertEqual(route("✳ Cards", cwd: folder, [], [plain]), .richInput)
    }

    /// The route carries the claude in the pane, whose folder the send is logged under.
    func testMatchingTitleSendsToThePaneEvenWithAnotherSpinner() {
        let c = client(title: title)
        XCTAssertEqual(route("dev:0:claude - \"⠂ Cards\"", cwd: folder, [c], [plain, inTmux]), .pane("%0", inTmux))
        XCTAssertEqual(route(title, cwd: nil, [c], [inTmux]), .pane("%0", inTmux))
    }

    func testClaudeThatIsSuspendedOrGoneIsUnclear() {
        XCTAssertEqual(route(title, cwd: folder, [client(title: title)], [inTmux], foreground: false), .unclear)
        XCTAssertEqual(route(title, cwd: folder, [client(tty: "/dev/ttys050", title: title)], [inTmux]), .unclear)
    }

    /// Custom titles an ordinary tab could show too.
    func testTitleThatIsNotOnlyTmuxsIsUnclear() {
        XCTAssertEqual(route("✳ Cards", cwd: "/Users/me/other", [client(title: "#T: ✳ Cards")], [inTmux]), .richInput)
        XCTAssertEqual(route("✳ Cards", cwd: "/Users/me/other", [client(title: "✳ Cards")], [inTmux, plain]), .unclear)
        XCTAssertEqual(route("dev", cwd: folder, [client(title: "dev")], [inTmux, plain]), .unclear)
        XCTAssertEqual(route("dev:0", cwd: folder, [client(title: "dev:0")], [inTmux, plain]), .unclear)
    }

    func testSameTitleOnTwoPanesIsUnclear() {
        XCTAssertEqual(route(title, cwd: folder,
                             [client(title: title), client("%1", tty: "/dev/ttys050", title: title)], [inTmux]), .unclear)
    }

    func testTabInAnotherFolderUsesRichInput() {
        XCTAssertEqual(route("✳ Other", cwd: "/Users/me/other", [client(title: title)], [inTmux]), .richInput)
        XCTAssertEqual(route("✳ Other", cwd: "/Users/me/other", [client(title: nil)], [inTmux]), .richInput)
    }

    func testOrdinaryClaudeTabUsesRichInputWhenTitlesTellThemApart() {
        XCTAssertEqual(route("✳ Something", cwd: folder, [client(title: title)], [inTmux, plain]), .richInput)
        XCTAssertEqual(route("✳ Something", cwd: nil, [client(title: title)], [inTmux, plain]), .richInput)
    }

    func testSameFolderWithoutProofIsUnclear() {
        XCTAssertEqual(route("✳ Something", cwd: folder.uppercased(), [client(title: title)], [inTmux]), .unclear)
        XCTAssertEqual(route("✳ Something", cwd: folder, [client(title: nil)], [inTmux, plain]), .unclear)
        XCTAssertEqual(route(nil, cwd: folder, [client(title: title)], [inTmux, plain]), .unclear)
    }

    /// Unreadable folders are a doubt, not a different folder.
    func testMissingFoldersWithoutTitlesAreUnclear() {
        XCTAssertEqual(route("✳ Something", cwd: nil, [client(title: nil)], [inTmux, plain]), .unclear)
        XCTAssertEqual(route("✳ Something", cwd: "/Users/me/other", [client(title: nil, cwd: nil)], [inTmux, plain]),
                       .unclear)
    }

    func testParsesWarpClientsOnly() {
        let line = "61915|%0|/dev/ttys042|1|Warp(v0.2026)|dev:0:claude - \"a | b\" "
        let names = TmuxSender.parseNames("61915:dev:a | b: c\ngarbage\n")
        XCTAssertEqual(TmuxSender.parseClient(line, names: names) { _ in "/x" },
                       .init(paneID: "%0", paneTTY: "/dev/ttys042", title: "dev:0:claude - \"a | b\" ",
                             sessionName: "dev", paneTitle: "a | b: c", cwd: "/x"))
        let off = line.replacingOccurrences(of: "|1|", with: "|0|")
        XCTAssertNotNil(TmuxSender.parseClient(off, names: names) { _ in nil })
        XCTAssertNil(TmuxSender.parseClient(off, names: names) { _ in nil }?.title)
        XCTAssertNil(TmuxSender.parseClient(line.replacingOccurrences(of: "Warp(", with: "iTerm2("), names: names) { _ in nil })
        XCTAssertNil(TmuxSender.parseClient("garbage", names: names) { _ in nil })
    }

    func testAProcessThatIsNotClaudeIsNeverInForeground() {
        XCTAssertFalse(ProcessWatcher.isInForeground(
            ClaudeSession(pid: getpid(), ttyPath: "/dev/ttys000", cwd: nil, startTime: 0)))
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

        XCTAssertEqual(TmuxSender.send(prompt, to: "t", server: server), .submitted)
        usleep(300_000)
        let got = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        XCTAssertEqual(got, "\u{1B}[200~\(prompt)\u{1B}[201~\r")
        XCTAssertEqual(TmuxSender.run(server + ["list-buffers"]), "") // nothing left behind
    }

    /// The Enter would run what waits in the other pane; with input off, nothing arrives.
    func testSynchronizedOrClosedPanesAreRefused() {
        TmuxSender.run(server + ["new-session", "-d", "-s", "t", "cat"])
        TmuxSender.run(server + ["split-window", "-t", "t", "cat"])
        TmuxSender.run(server + ["set-option", "-w", "-t", "t", "synchronize-panes", "on"])
        XCTAssertEqual(TmuxSender.send("hello", to: "t:0.0", server: server), .failed)
        TmuxSender.run(server + ["set-option", "-w", "-t", "t", "synchronize-panes", "off"])
        XCTAssertEqual(TmuxSender.send("hello", to: "t:0.0", server: server), .submitted)
        TmuxSender.run(server + ["select-pane", "-d", "-t", "t:0.0"])
        XCTAssertEqual(TmuxSender.send("hello", to: "t:0.0", server: server), .failed)
    }

    func testMissingPaneFails() {
        XCTAssertNotNil(TmuxSender.run(server + ["new-session", "-d", "-s", "t", "cat"]))
        XCTAssertEqual(TmuxSender.send("hello", to: "%99", server: server), .failed)
    }

    /// The pane takes the paste and closes before Enter.
    func testEnterThatFailsAfterThePasteIsNotAFailedPaste() {
        TmuxSender.run(server + ["new-session", "-d", "-s", "keep", "cat"])
        let reader = "stty raw -echo; head -c 5 > /dev/null"
        XCTAssertNotNil(TmuxSender.run(server + ["new-session", "-d", "-s", "t", reader]))
        usleep(500_000)
        XCTAssertEqual(TmuxSender.send("hello there", to: "t:0.0", server: server), .pasted)
    }
}
