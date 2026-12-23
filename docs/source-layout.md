# Source layout

What each file in `Sources/TypeFlow/` does. The overview and the diagram are in the README's
[How it works](../README.md#how-it-works).

| Source | Responsibility |
|---|---|
| `App.swift` | Lifecycle, ⌥Space hotkey, menu bar, launch-time Accessibility prompt |
| `ComposerWindow.swift` | The floating composer: footer, ⋯ menu, keyboard handling, suggestions and coach panels, Warp tab-follow + per-session drafts |
| `GhostTextView.swift` | Draws the gray inline suggestion (kept out of the text buffer) |
| `WordCompleter.swift` | Current-word completion via `NSSpellChecker` |
| `GrammarReviewer.swift` | The on-device suggestions (Foundation Models): grammar and word-form fixes, never auto-applied |
| `ContractionCorrector.swift` | The unambiguous apostrophe fixes (`dont`→`don't`) + `i`→`I`, and sentence starts / `i'm` capitalized |
| `DraftLanguage.swift` | English or Spanish per draft; Spanish pauses the English-only helpers |
| `EnglishCoach.swift` | The ⌘K coach and reply mode: bundled prompts and schemas, run through `codex`, `claude` or `agy` |
| `TrackChanges.swift` | Word diff from your draft to the coach's version (removed in red, added in green, slips in yellow) |
| `CoachInsights.swift` | Local, model-free notes for the coach panel from the learning log (inert unless configured) |
| `WingmanEnglishLog.swift` | One send's record and its optional tag; appends ⌘K-checked sends to the learning log (inert unless configured) |
| `ScreenText.swift` | Reply mode: a pasted screenshot, read on-device by Apple Vision |
| `SelectedText.swift` | Text selected in another app: right-click → TypeFlow (macOS Services) and the ⌥⌘E / ⌥⌘K / ⌥⌘T hotkeys |
| `SelectionCard.swift` | The small card under a selection: a translation or a quick correction |
| `Translator.swift` | English ↔ Spanish with Apple's on-device Translation framework |
| `Speaker.swift` | Read aloud with Apple's on-device voices |
| `ReadAloudPanel.swift` | ⌥⌘R's player |
| `GhostCompleter.swift` | On-device Foundation Models phrase completion, when there is no word to finish |
| `WarpInjector.swift` | The send path — keystroke synthesis into Warp's Rich Input, submitted only once Warp took the paste (`PasteWatch`) |
| `RichInputCheck.swift` | Confirms ⌃G opened Rich Input before anything is pasted |
| `TmuxSender.swift` | Sends to a `claude` inside tmux through tmux itself, and decides when that's safe |
| `WarpInspector.swift` | Reads Warp's active tab (its session database, else the window title) for session-following |
| `ProcessWatcher.swift` | `libproc` detection of `claude` sessions (adaptive polling) |
| `HotKey.swift` | Carbon hotkeys (⌥Space and the any-app shortcut table), and the double-tapped ⌥ ⌥ |
| `PTYWriter.swift` | **Legacy** — the old PTY-write path, not used |

## Build helpers and tests

Build helpers in `scripts/`: `make-cert.sh` (stable signing identity, once), `make-icon.sh` (renders `Resources/AppIcon.icns`), `make-app.sh` (build + bundle + sign). Unit tests in `Tests/TypeFlowTests`: send tags, contractions, suggestion placement, the coach files, the send failure, `TrackChanges`, `WordCompleter`, the any-app shortcuts, the right-click services, translation and read aloud.
