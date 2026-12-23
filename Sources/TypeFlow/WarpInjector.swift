import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Sends prompts into Warp's Rich Input editor instead of writing into the
/// PTY directly. This sidesteps every claude-CLI input quirk (cursor jumping
/// home, submit not firing, multi-line edit breaking) because Rich Input is
/// a proper editor that handles paste, edit, and submit natively.
///
/// Mechanism:
///   1. Activate Warp.
///   2. ⌃G to open Rich Input (posted to Warp's pid so global hotkeys can't steal it). (⌃G *toggles* Rich Input in Warp; because we
///      close it again after every submit, it's reliably closed when we get
///      here, so this press reliably opens it.) Then CONFIRM it opened
///      (`RichInputCheck`): in a tab where Warp hasn't recognized claude yet, ⌃G
///      reaches claude and opens its editor (vim). Unconfirmed → stop: no paste,
///      no ↵, no second ⌃G, pasteboard untouched; the composer keeps the text.
///   3. Put text on the pasteboard.
///   4. ⌘V to paste, then CONFIRM Warp took the text (`PasteWatch`). It reads the
///      pasteboard when it gets to the ⌘V, which can be seconds later if it is
///      busy: until then, restoring the pasteboard would make it paste (and ↵
///      submit) whatever the user had copied before. Unconfirmed → no ↵, and our
///      text stays on the pasteboard until the ⌘V can't be pending anymore.
///   5. Restore pasteboard, then ↵ to submit (when `autoSubmit` is true).
///   6. ⌃G again to close Rich Input, so keyboard focus returns to claude's TUI
///      and its interactive prompts (arrow-key menus, y/n) are navigable. Only
///      when we submitted — an un-submitted draft is left open for editing.
///   7. Restore pasteboard.
///
/// Requires the Accessibility permission (one-time grant in System Settings →
/// Privacy & Security → Accessibility).
enum WarpInjector {
    enum InjectError: Error, CustomStringConvertible {
        case noAccessibilityPermission
        case warpNotRunning
        case warpNotFrontmost
        /// ⌃G didn't open Rich Input; nothing else was typed.
        case richInputNotOpened
        /// Warp is frozen; nothing was typed.
        case warpNotResponding
        /// ⌘V was typed but Warp didn't take the text in time: it may still.
        case pasteNotConfirmed

        static let notRespondingMessage = "Warp isn't responding — text kept"
        static let pasteNotConfirmedMessage = "Not submitted — check Warp's input"

        /// Shown in the composer's footer (not an alert) for `richInputNotOpened`.
        static let richInputMessage = "Couldn't open Warp's input — text kept"

        /// Said in the composer's footer; the others need an alert.
        var showsInFooter: Bool {
            switch self {
            case .richInputNotOpened, .warpNotResponding, .pasteNotConfirmed: return true
            case .noAccessibilityPermission, .warpNotRunning, .warpNotFrontmost: return false
            }
        }

        var description: String {
            switch self {
            case .noAccessibilityPermission:
                return "TypeFlow needs Accessibility permission to send keystrokes to Warp. " +
                       "Grant it in System Settings → Privacy & Security → Accessibility."
            case .warpNotRunning:
                return "Warp doesn't appear to be running."
            case .warpNotFrontmost:
                return "Warp didn't come to the front, so nothing was sent. Your draft is still here — try again."
            case .richInputNotOpened:
                return Self.richInputMessage
            case .warpNotResponding:
                return Self.notRespondingMessage
            case .pasteNotConfirmed:
                return Self.pasteNotConfirmedMessage
            }
        }
    }

    /// Bundle identifiers for Warp (Stable / Preview).
    private static let warpBundleIDs = [
        "dev.warp.Warp-Stable",
        "dev.warp.Warp",
        "dev.warp.Warp-Preview",
    ]

    static func isWarp(_ app: NSRunningApplication?) -> Bool {
        warpBundleIDs.contains(app?.bundleIdentifier ?? "")
    }

    /// Delays tuned to give Warp time to open Rich Input and process the paste.
    private static let postActivateMicros: UInt32 = 60_000  // 60ms, once Warp is confirmed frontmost
    /// Upper bounds for the two waits before any keystroke is synthesized.
    private static let modifierReleaseTimeout: TimeInterval = 1.0
    private static let activationTimeout: TimeInterval = 1.0
    private static let debug = ProcessInfo.processInfo.environment["TYPEFLOW_DEBUG"] == "1"
    private static let postRichInputMicros: UInt32 = 150_000 // 150ms — opening RI takes a beat
    /// How long to wait for Rich Input to show up after ⌃G before giving up.
    private static let richInputTimeout: TimeInterval = 0.8
    /// How long an answering Warp gets to take the text.
    private static let pasteTimeout: TimeInterval = 2
    /// How long to wait for a frozen Warp, at each step.
    private static let frozenLimit: TimeInterval = 5
    /// A send from ⌃G to ↵ takes ~0.3 s; past this, Warp stalled.
    private static let slowSend: TimeInterval = 0.8
    private static let postSubmitMicros: UInt32 = 80_000    // 80ms before closing Rich Input

    /// Returns true if Accessibility is already granted; otherwise triggers
    /// the system prompt (only on first call) and returns false.
    static func checkAccessibility(prompt: Bool = true) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let opts: CFDictionary = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(opts)
    }

    /// `text` is pasted as is — any provenance prefix is already in it
    /// (`ComposerSend.payload()`).
    static func send(_ text: String, autoSubmit: Bool = true) throws {
        guard checkAccessibility(prompt: true) else {
            throw InjectError.noAccessibilityPermission
        }
        guard let warp = findWarp() else {
            throw InjectError.warpNotRunning
        }

        // 0. Wait for the user to let go of modifiers (e.g. ⌥ from ⌥↵). A held
        //    key merges into our synthetic events: ⌃G becomes ⌃⌥G and ↵ becomes
        //    ⌥↵ (a newline in claude), so the prompt never submits.
        waitForModifierRelease()

        // 1. Activate Warp, and CONFIRM it's frontmost before typing anything.
        //    macOS 14+ activation is cooperative: we yield first, and a fixed
        //    sleep isn't enough — if Warp isn't in front, the keystrokes land
        //    back in TypeFlow and the prompt is silently lost.
        NSApp.yieldActivation(to: warp)
        warp.activate(options: [])
        guard waitUntilFrontmost(warp) else {
            log("send aborted: frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil")")
            throw InjectError.warpNotFrontmost
        }
        usleep(postActivateMicros)
        log("send: Warp frontmost, injecting \(text.count) chars")

        // 2. ⌃G — open Rich Input, and confirm it opened before typing anything else.
        var before = RichInputCheck.Snapshot()
        _ = RichInputCheck.wait(timeout: .infinity, frozenLimit: frozenLimit) {
            before = RichInputCheck.snapshot(of: warp)
            return before.answered ? .yes : .noAnswer
        }
        guard before.answered else { throw InjectError.warpNotResponding }
        let tab = TmuxSender.normalize(WarpInspector.focusedWindowTitle())
        let started = Date()
        sendKey(keyCode: UInt16(kVK_ANSI_G), modifiers: .maskControl, to: warp)
        let check = RichInputCheck.waitUntilOpened(warp, from: before, timeout: richInputTimeout,
                                                   frozenLimit: frozenLimit)
        log("send: rich input \(check.opened ? "opened" : "NOT opened") before=\(before) after=\(check.last)")
        guard check.opened else { throw InjectError.richInputNotOpened }
        usleep(postRichInputMicros)

        // 3. Stash and replace pasteboard.
        let borrowed = Borrowed(text)

        // 4. ⌘V — paste, and confirm Warp took the text before touching anything else.
        let pastedAt = Date()
        sendKey(keyCode: UInt16(kVK_ANSI_V), modifiers: .maskCommand, to: warp)
        let watch = PasteWatch(wasRead: { borrowed.wasRead }, answers: { RichInputCheck.answers(warp) })
        let taken = RichInputCheck.wait(timeout: pasteTimeout, frozenLimit: frozenLimit, every: 0.01, watch.ask) == .yes
        log("send: paste \(taken ? "taken" : "NOT confirmed") after \(Int(Date().timeIntervalSince(pastedAt) * 1000)) ms")
        // Something copied meanwhile may be what Warp pasted: never submit that.
        guard taken, borrowed.isOurs else {
            restoreLater(borrowed, watch: watch, warp: warp)
            throw InjectError.pasteNotConfirmed
        }

        // 5. Restore pasteboard, and ↵ — submit.
        borrowed.giveBack()
        if autoSubmit {
            // Another tab in front by now would get the ↵. Usually its own input is
            // closed; after a stall, long enough to switch, the title must match too.
            guard RichInputCheck.snapshot(of: warp).editorMenuEnabled == true,
                  Date().timeIntervalSince(started) < slowSend
                    || TmuxSender.normalize(WarpInspector.focusedWindowTitle()) == tab else {
                log("send: Rich Input is not in front anymore, not submitted")
                throw InjectError.pasteNotConfirmed
            }
            sendKey(keyCode: UInt16(kVK_Return), modifiers: [], to: warp)
            usleep(postSubmitMicros)

            // 6. ⌃G again — close Rich Input so keyboard focus returns to
            //    claude's TUI. Warp's ⌃G toggles Rich Input (show/hide) and it
            //    stays open after a submit, otherwise swallowing the keys claude
            //    expects for its interactive prompts (arrow-key menus, y/n).
            sendKey(keyCode: UInt16(kVK_ANSI_G), modifiers: .maskControl, to: warp)
            usleep(postRichInputMicros)
        }
    }

    // MARK: - The borrowed pasteboard

    /// The user's pasteboard while our text is on it. The text is a promise: macOS
    /// asks for it only when some app reads it, which is how we know it was read.
    final class Borrowed: NSObject, NSPasteboardItemDataProvider {
        private let pb: NSPasteboard
        private let text: String
        private let saved: [[(NSPasteboard.PasteboardType, Data)]]
        private var ours = 0
        private let lock = NSLock()
        private var read = false

        /// The one a stalled send still holds. A new send takes over what it saved:
        /// what is on the pasteboard by then is only our earlier prompt.
        private static var pending: Borrowed?

        /// Clipboard managers skip what carries these (nspasteboard.org).
        private static let skipMarks = ["org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"]

        init(_ text: String, on pb: NSPasteboard = .general) {
            self.pb = pb
            self.text = text
            if let old = Self.pending, old.pb.name == pb.name, pb.changeCount == old.ours {
                saved = old.saved
            } else {
                saved = SelectedText.clipboardItems(pb)
            }
            super.init()
            Self.pending = nil
            let item = NSPasteboardItem()
            item.setDataProvider(self, forTypes: [.string])
            for mark in Self.skipMarks { item.setData(Data(), forType: .init(mark)) }
            pb.clearContents()
            pb.writeObjects([item])
            ours = pb.changeCount
        }

        /// Whether our text is still what a ⌘V would paste.
        var isOurs: Bool { pb.changeCount == ours }

        /// Whether any app has read the text yet.
        var wasRead: Bool { lock.withLock { read } }

        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                        provideDataForType type: NSPasteboard.PasteboardType) {
            item.setString(text, forType: type)
            lock.withLock { read = true }
        }

        func keepForLater() { Self.pending = self }

        /// Puts the user's pasteboard back, unless something newer was copied.
        func giveBack() {
            if Self.pending === self { Self.pending = nil }
            if isOurs { SelectedText.restoreClipboard(saved, to: pb) }
        }
    }

    /// Whether Warp has taken the paste: the text was read, and Warp is answering.
    /// Both are needed. A clipboard manager may be the reader, but a Warp that
    /// hasn't got to the ⌘V because it is frozen doesn't answer.
    final class PasteWatch {
        private let wasRead: () -> Bool
        private let answers: () -> Bool
        private let started = Date()
        private var answeringSince: Date?
        /// Warp must keep answering this long after the read, to have put the text in.
        static let settle: TimeInterval = 0.06
        /// Until then an unread text is just waited for: Warp may be asking us for
        /// it, and a question of ours would hold both up.
        static let patience: TimeInterval = 0.5

        init(wasRead: @escaping () -> Bool, answers: @escaping () -> Bool) {
            self.wasRead = wasRead
            self.answers = answers
        }

        func ask() -> RichInputCheck.Answer {
            guard wasRead() else {
                guard Date().timeIntervalSince(started) > Self.patience else { return .noAnswer }
                return answers() ? .notYet : .noAnswer
            }
            guard answers() else { answeringSince = nil; return .noAnswer }
            let since = answeringSince ?? Date()
            answeringSince = since
            return Date().timeIntervalSince(since) >= Self.settle ? .yes : .notYet
        }
    }

    /// A ⌘V Warp hasn't got to yet must find our text, never the user's old
    /// clipboard. So that comes back only once Warp took the text, or has been
    /// answering long enough to have handled the key, or quit.
    private static func restoreLater(_ borrowed: Borrowed, watch: PasteWatch, warp: NSRunningApplication) {
        borrowed.keepForLater()
        DispatchQueue.global(qos: .utility).async {
            while !warp.isTerminated,
                  RichInputCheck.wait(timeout: pasteTimeout, frozenLimit: 60, every: 0.1, watch.ask) == .noAnswer {}
            Thread.sleep(forTimeInterval: 1) // nothing hurries this one: let a waking Warp catch up
            DispatchQueue.main.async {
                log("send: clipboard restored after a stalled paste")
                borrowed.giveBack()
            }
        }
    }

    /// Brings Warp to the front without typing anything (tmux sends and copies).
    static func activateWarp() {
        guard let warp = findWarp() else { return }
        NSApp.yieldActivation(to: warp)
        warp.activate(options: [])
    }

    // MARK: - Helpers

    static func waitForModifierRelease() {
        let held: CGEventFlags = [.maskAlternate, .maskCommand, .maskControl, .maskShift]
        let deadline = Date().addingTimeInterval(modifierReleaseTimeout)
        while !CGEventSource.flagsState(.hidSystemState).intersection(held).isEmpty,
              Date() < deadline {
            usleep(10_000)
        }
    }

    private static func waitUntilFrontmost(_ app: NSRunningApplication) -> Bool {
        let deadline = Date().addingTimeInterval(activationTimeout)
        while Date() < deadline {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                return true
            }
            // Let the run loop deliver the activation notifications.
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        return false
    }

    private static func log(_ message: String) {
        if debug { fputs("TypeFlow: \(message)\n", stderr) }
    }

    private static func findWarp() -> NSRunningApplication? {
        for id in warpBundleIDs {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
                return app
            }
        }
        return nil
    }

    /// Posts the key straight to Warp's process rather than the system-wide HID
    /// stream. Global hotkeys only see the HID stream, so another app's shortcut
    /// can't steal the keystroke (the Gemini app grabs ⌃G globally, which sent
    /// our prompts to Gemini instead of Warp's Rich Input).
    private static func sendKey(keyCode: UInt16, modifiers: CGEventFlags, to app: NSRunningApplication) {
        let src = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: src,
                                 virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: src,
                               virtualKey: keyCode, keyDown: false)
        else { return }
        down.flags = modifiers
        up.flags = modifiers
        down.postToPid(app.processIdentifier)
        up.postToPid(app.processIdentifier)
    }
}
