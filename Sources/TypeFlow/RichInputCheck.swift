import AppKit
import ApplicationServices

/// Tells whether ⌃G really opened Warp's Rich Input, before anything is pasted.
///
/// In a fresh tab Warp may not have recognized claude yet, so ⌃G goes through to
/// claude itself, which opens its external editor (vim). Pasting and pressing ↵
/// there would type the prompt into whatever has focus. So the send compares
/// Warp's Accessibility state before and after ⌃G, and stops unless it changed
/// the way an opened Rich Input changes it.
///
/// Read-only: only AX attributes are read, nothing is pressed.
enum RichInputCheck {
    /// What Warp's Accessibility tree shows at one moment.
    struct Snapshot: Equatable {
        /// Edit › "Clear Command Editor" is enabled: an input editor has focus.
        var editorMenuEnabled: Bool?
        /// The focused element (Warp exposes one text area per focused editor).
        var focusedRole: String?
        /// Length of the focused element's value. Warp exposes the terminal's
        /// text there; an editor that just opened is empty or much shorter.
        var focusedValueLength: Int?
        /// Identity of the focused element, to notice that focus moved.
        var focusedHash: Int?

        /// Whether Warp answered at all; a frozen Warp leaves everything unknown.
        var answered: Bool { self != Snapshot() }
    }

    /// How long one Accessibility question may take. The system default (6 s)
    /// would hang the composer for as long as Warp is frozen.
    private static let answerTimeout: Float = 0.25

    private static func axApp(_ warp: NSRunningApplication) -> AXUIElement {
        let app = AXUIElementCreateApplication(warp.processIdentifier)
        AXUIElementSetMessagingTimeout(app, answerTimeout)
        return app
    }

    static func snapshot(of warp: NSRunningApplication) -> Snapshot {
        let app = axApp(warp)
        var s = Snapshot()
        if let focused = element(app, kAXFocusedUIElementAttribute) {
            s.focusedRole = string(focused, kAXRoleAttribute)
            s.focusedValueLength = string(focused, kAXValueAttribute)?.utf16.count
            s.focusedHash = Int(CFHash(focused))
        }
        s.editorMenuEnabled = menuItem(in: app, menu: "Edit", title: "Clear Command Editor")
            .flatMap { bool($0, kAXEnabledAttribute) }
        return s
    }

    /// True when the change from `before` to `after` is Rich Input opening.
    /// Unknown (nil) signals never count as evidence.
    static func opened(from before: Snapshot, to after: Snapshot) -> Bool {
        if before.editorMenuEnabled == false, after.editorMenuEnabled == true { return true }
        return false
    }

    /// Polls until `opened` holds, or Warp has been answering for `timeout`
    /// without it. Returns the last snapshot too, for the debug log.
    static func waitUntilOpened(_ warp: NSRunningApplication, from before: Snapshot,
                                timeout: TimeInterval, frozenLimit: TimeInterval) -> (opened: Bool, last: Snapshot) {
        var last = before
        let result = wait(timeout: timeout, frozenLimit: frozenLimit) {
            last = snapshot(of: warp)
            return opened(from: before, to: last) ? .yes : last.answered ? .notYet : .noAnswer
        }
        return (result == .yes, last)
    }

    // MARK: - The paste

    /// The text in Warp's focused editor; nil when Warp doesn't answer.
    static func focusedText(of warp: NSRunningApplication) -> String? {
        guard let focused = element(axApp(warp), kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(focused, answerTimeout)
        return string(focused, kAXValueAttribute)
    }

    /// Whether `text` landed in the editor. Spaces and line breaks don't count:
    /// an editor may show them differently. `before` is what it held already.
    static func pasted(_ text: String, before: String, after: String) -> Bool {
        let wanted = squeeze(text)
        guard !wanted.isEmpty else { return after != before }
        return count(of: wanted, in: squeeze(after)) > count(of: wanted, in: squeeze(before))
    }

    private static func squeeze(_ s: String) -> String { s.filter { !$0.isWhitespace } }

    private static func count(of part: String, in whole: String) -> Int {
        whole.components(separatedBy: part).count - 1
    }

    // MARK: - Waiting for a Warp that may be frozen

    enum Answer { case yes, notYet, noAnswer }

    /// Asks until the answer is `.yes`. Only the time Warp spends answering counts
    /// towards `timeout`, so a freeze doesn't use it up; `frozenLimit` ends the
    /// wait whatever happens. Returns the last answer.
    static func wait(timeout: TimeInterval, frozenLimit: TimeInterval, every step: TimeInterval = 0.02,
                     _ ask: () -> Answer) -> Answer {
        let start = Date()
        var answering: TimeInterval = 0
        while true {
            let asked = Date()
            let answer = ask()
            if answer == .yes { return .yes }
            if Thread.isMainThread {
                RunLoop.current.run(until: Date().addingTimeInterval(step))
            } else {
                Thread.sleep(forTimeInterval: step) // no run loop to serve there
            }
            if answer == .notYet { answering += Date().timeIntervalSince(asked) }
            if answering >= timeout || Date().timeIntervalSince(start) >= frozenLimit { return answer }
        }
    }

    // MARK: - AX helpers

    private static func menuItem(in app: AXUIElement, menu: String, title: String) -> AXUIElement? {
        guard let bar = element(app, kAXMenuBarAttribute) else { return nil }
        for top in children(bar) where string(top, kAXTitleAttribute) == menu {
            for list in children(top) {
                for item in children(list) where string(item, kAXTitleAttribute) == title { return item }
            }
        }
        return nil
    }

    private static func children(_ el: AXUIElement) -> [AXUIElement] {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &value) == .success
        else { return [] }
        return value as? [AXUIElement] ?? []
    }

    private static func element(_ el: AXUIElement, _ attr: String) -> AXUIElement? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func string(_ el: AXUIElement, _ attr: String) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func bool(_ el: AXUIElement, _ attr: String) -> Bool? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &value) == .success else { return nil }
        return value as? Bool
    }
}
