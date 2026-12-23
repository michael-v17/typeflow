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
        let sessionName: String
        /// The title claude set inside the pane.
        let paneTitle: String
        /// Where `tmux` was launched — the folder Warp has on record for its tab.
        let cwd: String?
    }

    enum Route: Equatable {
        /// Not a tmux tab: send through Warp's Rich Input.
        case richInput
        /// The front tab shows this pane, and this claude is what it is running.
        case pane(String, ClaudeSession)
        /// The front tab is, or may be, tmux, but which claude is not certain.
        case unclear
    }

    // MARK: - Routing

    /// `paneTTYs`: every tmux pane's tty, to tell claude sessions inside tmux
    /// from those running directly in a Warp tab. `isForeground`: whether typing
    /// in that session's terminal reaches claude (`ProcessWatcher.isInForeground`).
    static func route(windowTitle: String?, tabCwd: String?, clients: [Client],
                      paneTTYs: Set<String>, sessions: [ClaudeSession],
                      isForeground: (ClaudeSession) -> Bool) -> Route {
        guard !clients.isEmpty else { return .richInput }

        // The title is live. A match is proof when only tmux could have written it.
        let shown = normalize(windowTitle)
        let matches = shown.isEmpty ? [] : clients.filter { normalize($0.title) == shown }
        if let first = matches.first {
            guard matches.allSatisfy({ $0.paneID == first.paneID && isDistinctive($0) }),
                  let session = sessions.first(where: { $0.ttyPath == first.paneTTY }),
                  isForeground(session) else { return .unclear }
            return .pane(first.paneID, session)
        }

        // No title match. The folder can only raise a doubt, never settle it: a
        // tmux tab and an ordinary claude tab are often open in the same folder.
        // A folder that couldn't be read is no evidence of a different one.
        let maybeFront = clients.filter { $0.cwd == nil || tabCwd == nil || samePath($0.cwd, tabCwd) }
        if maybeFront.isEmpty { return .richInput }
        let titlesTellApart = maybeFront.allSatisfy { !normalize($0.title).isEmpty } && !shown.isEmpty
        let plainClaude = sessions.contains {
            !paneTTYs.contains($0.ttyPath) && (tabCwd == nil || samePath($0.cwd, tabCwd))
        }
        return titlesTellApart && plainClaude ? .richInput : .unclear
    }

    /// Whether the title names both the tmux session and what runs in it, as
    /// tmux's own default does. A custom `#T` or `#S` could equal the title of an
    /// ordinary tab (claude's summary, a folder's name), so it proves nothing.
    private static func isDistinctive(_ c: Client) -> Bool {
        let title = normalize(c.title), session = normalize(c.sessionName), pane = normalize(c.paneTitle)
        return !session.isEmpty && !pane.isEmpty && title.contains(session) && title.contains(pane)
            && title.count > max(session.count, pane.count)
    }

    /// Letters and digits only: claude's title starts with a spinner that changes
    /// between two reads.
    static func normalize(_ s: String?) -> String {
        (s ?? "").lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// macOS paths ignore case, and Warp records them as they were typed.
    private static func samePath(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return false }
        return a.caseInsensitiveCompare(b) == .orderedSame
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
                          sessions: sessions,
                          isForeground: ProcessWatcher.isInForeground)
        if ProcessInfo.processInfo.environment["TYPEFLOW_DEBUG"] == "1" {
            fputs("TypeFlow: tmux route=\(route) clients=\(clients.count)\n", stderr)
        }
        return route
    }

    /// `#{client_termtype}` is what the terminal calls itself ("Warp(v0.…)").
    static let clientFormat = "#{client_pid}|#{pane_id}|#{pane_tty}|#{set-titles}|#{client_termtype}|#{T:set-titles-string}"

    /// Read apart from `clientFormat`: both end in free text. No session name has a ":".
    static let nameFormat = "#{client_pid}:#{session_name}:#{pane_title}"

    private static func clients() -> [Client] {
        guard let list = run(["list-clients", "-F", clientFormat]), !list.isEmpty else { return [] }
        let names = parseNames(run(["list-clients", "-F", nameFormat]) ?? "")
        return list.split(separator: "\n").compactMap {
            parseClient(String($0), names: names, cwd: ProcessWatcher.workingDirectory(pid:))
        }
    }

    static func parseNames(_ output: String) -> [pid_t: (session: String, pane: String)] {
        var names: [pid_t: (session: String, pane: String)] = [:]
        for line in output.split(separator: "\n") {
            let f = line.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            if f.count == 3, let pid = pid_t(f[0]) { names[pid] = (f[1], f[2]) }
        }
        return names
    }

    /// nil for a malformed line, or a client in a terminal that isn't Warp.
    static func parseClient(_ line: String, names: [pid_t: (session: String, pane: String)],
                            cwd: (pid_t) -> String?) -> Client? {
        let f = line.split(separator: "|", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
        guard f.count == 6, let pid = pid_t(f[0]), f[1].hasPrefix("%"),
              f[4].isEmpty || f[4].hasPrefix("Warp") else { return nil }
        return Client(paneID: f[1], paneTTY: f[2], title: f[3] == "1" ? f[5] : nil,
                      sessionName: names[pid]?.session ?? "", paneTitle: names[pid]?.pane ?? "", cwd: cwd(pid))
    }

    // MARK: - Sending

    /// Time for claude to take the paste in before Enter.
    private static let postPasteMicros: UInt32 = 300_000

    enum Delivery {
        case submitted
        /// The prompt is in the pane, but Enter wasn't confirmed: pasting it again
        /// would double it.
        case pasted
        /// Nothing reached the pane.
        case failed
    }

    /// Pastes `text` into the pane and submits it.
    /// `server` picks another tmux server (tests use a throwaway one).
    static func send(_ text: String, to pane: String, server: [String] = []) -> Delivery {
        // Synchronized panes would all take the Enter; one with input off ignores
        // everything, without an error.
        func takesInputAlone() -> Bool {
            run(server + ["display-message", "-p", "-t", pane, "#{pane_synchronized}#{pane_input_off}"])?
                .trimmingCharacters(in: .whitespacesAndNewlines) == "00"
        }
        guard takesInputAlone() else { return .failed }
        let buffer = "typeflow-\(UUID().uuidString)" // tmux shares buffers between all its clients
        // A pane scrolled back (copy mode) would take Enter as a copy-mode key.
        guard run(server + ["copy-mode", "-q", "-t", pane]) != nil,
              run(server + ["load-buffer", "-b", buffer, "-"], input: text) != nil else { return .failed }
        // -p: bracketed, so new lines don't submit. -r: keep them as they are.
        guard run(server + ["paste-buffer", "-p", "-r", "-d", "-b", buffer, "-t", pane]) != nil else {
            run(server + ["delete-buffer", "-b", buffer])
            return .failed
        }
        usleep(postPasteMicros)
        guard takesInputAlone() else { return .pasted }
        return run(server + ["send-keys", "-t", pane, "Enter"]) != nil ? .submitted : .pasted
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
