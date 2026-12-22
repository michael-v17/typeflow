import Foundation

/// Sends a prompt to a `claude` running inside tmux.
///
/// Warp doesn't recognize claude behind tmux, so it never opens Rich Input there:
/// ⌃G goes through to claude, which opens its external editor (vi). tmux can
/// deliver the text itself instead (a bracketed paste, then Enter), with no
/// keystroke synthesis and no pasteboard.
///
/// A tmux send goes to one exact pane, whatever tab is in front, so it only
/// happens when Warp's front tab is certainly that pane's (`route`). Not sure →
/// `.unclear`, and the caller copies the prompt for the user to paste.
enum TmuxSender {
    /// One terminal attached to tmux, and the pane it is showing.
    struct Client: Equatable {
        let paneID: String
        let paneTTY: String
        /// The window title tmux gives this terminal; nil when `set-titles` is off.
        let title: String?
        /// Where `tmux` was launched — the folder Warp has on record for its tab.
        let cwd: String?
    }

    enum Route: Equatable {
        /// Not a tmux tab: send through Warp's Rich Input.
        case richInput
        /// The front tab shows this pane, and claude is running in it.
        case pane(String)
        /// The front tab is, or may be, tmux, but which claude is not certain.
        case unclear
    }

    // MARK: - Routing

    /// `paneTTYs`: every tmux pane's tty, to tell claude sessions inside tmux
    /// from those running directly in a Warp tab.
    static func route(windowTitle: String?, tabCwd: String?, clients: [Client],
                      paneTTYs: Set<String>, sessions: [ClaudeSession]) -> Route {
        guard !clients.isEmpty else { return .richInput }

        // The title is live and names the tmux session, so a match is proof.
        let shown = normalize(windowTitle)
        if !shown.isEmpty {
            let panes = clients.filter { normalize($0.title) == shown }.map { ($0.paneID, $0.paneTTY) }
            if let first = panes.first {
                let one = panes.allSatisfy { $0.0 == first.0 }
                return one && sessions.contains { $0.ttyPath == first.1 } ? .pane(first.0) : .unclear
            }
        }

        // No title match. The folder can only raise a doubt, never settle it: a
        // tmux tab and an ordinary claude tab are often open in the same folder.
        guard let tabCwd else { return .richInput }
        let sameFolder = clients.filter { samePath($0.cwd, tabCwd) }
        if sameFolder.isEmpty { return .richInput }
        let titlesTellApart = sameFolder.allSatisfy { !normalize($0.title).isEmpty } && !shown.isEmpty
        let plainClaude = sessions.contains { !paneTTYs.contains($0.ttyPath) && samePath($0.cwd, tabCwd) }
        return titlesTellApart && plainClaude ? .richInput : .unclear
    }

    /// Letters and digits only: claude's title starts with a spinner that changes
    /// between two reads.
    private static func normalize(_ s: String?) -> String {
        (s ?? "").lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// macOS paths ignore case, and Warp records them as they were typed.
    private static func samePath(_ a: String?, _ b: String) -> Bool {
        a?.caseInsensitiveCompare(b) == .orderedSame
    }

    // MARK: - Reading tmux

    /// The route for what is in front of the user right now.
    static func currentRoute(sessions: [ClaudeSession]) -> Route {
        let clients = clients()
        guard !clients.isEmpty else { return .richInput } // no tmux: nothing more to read
        let panes = run(["list-panes", "-a", "-F", "#{pane_tty}"]) ?? ""
        let route = route(windowTitle: WarpInspector.focusedWindowTitle(),
                          tabCwd: WarpInspector.activeTab()?.cwd,
                          clients: clients,
                          paneTTYs: Set(panes.split(separator: "\n").map(String.init)),
                          sessions: sessions)
        if ProcessInfo.processInfo.environment["TYPEFLOW_DEBUG"] == "1" {
            fputs("TypeFlow: tmux route=\(route) clients=\(clients.count)\n", stderr)
        }
        return route
    }

    /// `#{client_termtype}` is what the terminal calls itself ("Warp(v0.…)").
    static let clientFormat = "#{client_pid}|#{pane_id}|#{pane_tty}|#{set-titles}|#{client_termtype}|#{T:set-titles-string}"

    private static func clients() -> [Client] {
        (run(["list-clients", "-F", clientFormat]) ?? "").split(separator: "\n").compactMap {
            parseClient(String($0), cwd: ProcessWatcher.workingDirectory(pid:))
        }
    }

    /// nil for a malformed line, or a client in a terminal that isn't Warp.
    static func parseClient(_ line: String, cwd: (pid_t) -> String?) -> Client? {
        let f = line.split(separator: "|", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
        guard f.count == 6, let pid = pid_t(f[0]), f[1].hasPrefix("%"),
              f[4].isEmpty || f[4].hasPrefix("Warp") else { return nil }
        return Client(paneID: f[1], paneTTY: f[2], title: f[3] == "1" ? f[5] : nil, cwd: cwd(pid))
    }

    // MARK: - Sending

    /// Time for claude to take the paste in before Enter.
    private static let postPasteMicros: UInt32 = 300_000

    /// Pastes `text` into the pane and submits it. False when tmux refused.
    /// `server` picks another tmux server (tests use a throwaway one).
    static func send(_ text: String, to pane: String, server: [String] = []) -> Bool {
        let buffer = "typeflow"
        // A pane scrolled back (copy mode) would take Enter as a copy-mode key.
        guard run(server + ["copy-mode", "-q", "-t", pane]) != nil,
              run(server + ["load-buffer", "-b", buffer, "-"], input: text) != nil else { return false }
        // -p: bracketed, so new lines don't submit. -r: keep them as they are.
        guard run(server + ["paste-buffer", "-p", "-r", "-d", "-b", buffer, "-t", pane]) != nil else {
            _ = run(server + ["delete-buffer", "-b", buffer])
            return false
        }
        usleep(postPasteMicros)
        return run(server + ["send-keys", "-t", pane, "Enter"]) != nil
    }

    /// GUI apps get a minimal PATH, so look where the package managers install it.
    private static let executable = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/opt/local/bin/tmux"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    /// tmux's output, or nil when it is missing, fails or takes over 2 seconds.
    @discardableResult
    static func run(_ args: [String], input: String? = nil) -> String? {
        guard let executable else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = ["-u"] + args // UTF-8, which a GUI app's environment doesn't announce
        let out = Pipe(), stdin = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = input == nil ? FileHandle.nullDevice : stdin
        guard (try? p.run()) != nil else { return nil }
        let timeout = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2, execute: timeout)
        defer { timeout.cancel() }
        if let input {
            // A dead reader must not kill the app with SIGPIPE.
            _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            try? stdin.fileHandleForWriting.close()
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}
