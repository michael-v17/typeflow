<div align="center">

<img src="assets/icon.png" width="128" alt="TypeFlow" />

# TypeFlow

**Native macOS text intelligence for the prompts you write to AI agents.**

[![macOS](https://img.shields.io/badge/macOS-26%2B-000000?style=flat-square&logo=apple&logoColor=white)](#requirements)
[![Swift](https://img.shields.io/badge/Swift-5-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue?style=flat-square)](LICENSE)
[![Release](https://img.shields.io/badge/release-v0.1-orange?style=flat-square)](#roadmap)

Autocorrect · inline completion · grammar · dictation — right where you talk to Claude Code.

[Features](#features) · [Measured](#measured) · [Install](#install) · [Usage](#usage) · [How it works](#how-it-works) · [Roadmap](#roadmap) · [Why this exists](#why-this-exists) · [Privacy](#privacy)

<img src="assets/hero.png" alt="TypeFlow's English coach correcting a prompt before it goes to Claude Code" />

<sub>⌘K on a prompt before it goes to Claude Code: a score, the corrected version, and why.</sub>

</div>

---

Terminal emulators don't use `NSTextView`, so they bypass Apple's entire writing stack. TypeFlow is a small floating composer that gives you the full Apple text experience, then hands your prompt to **Warp's Rich Input** editor — which pastes and submits it into the focused `claude` session natively. No copy/paste. No clipboard hijack (the pasteboard is saved and restored).

> [!NOTE]
> **v0.1** — works end-to-end on macOS 26 (Tahoe). Sending works with Claude Code in Warp only for now; the [selection shortcuts](#beyond-claude-code) work in any app. [Roadmap below](#roadmap).

## Features

- **Apple text intelligence in the composer** — autocorrect, continuous spellcheck, grammar, text replacement, Writing Tools. Smart quotes/dashes are **off** on purpose so `"strings"` and `--flags` in your prompts aren't mangled.
- **Contraction autocorrect** — fixed as you type, in any draft language: `dont` → `don't`, `im` → `I'm`, a lone `i` → `I`. Ones that are also real words (`cant`, `its`, `well`, …) are never auto-fixed.
- **Sentence starts capitalized** — `give me` → `Give me`, and `i'm` → `I'm`, once the word is typed. Only a plain lowercase word, so `--force` or `iOS` stay as typed; ⌘Z undoes it.
- **Apple dictation** — a mic button (or your system dictation shortcut) dictates straight into the composer.
- **Straight into Claude Code** — ↵ hands the prompt to Warp's Rich Input in the focused tab, which submits it to `claude`. Nothing is pasted until Rich Input is confirmed open; otherwise the composer keeps the text.
- **Keep-open mode** (default on) — Enter sends but leaves the composer open for rapid multi-send.
- **Multi-session aware** — the composer **follows the focused Warp tab** and keeps a **separate draft per `claude` session**, so switching tabs never loses what you typed.

![A prompt sent from the composer into Claude Code in the focused Warp tab](assets/sent.png)

<p align="center"><sub>The composer under Warp: ↵ put the prompt into the focused <code>claude</code> session.</sub></p>

- **Inline word completion** — finishes the word you're typing (`becom` → `become`) as gray ghost text via the system dictionary: instant, local, English or Spanish detected per draft. **Tab** accepts.
- **On-device suggestions** — while you pause on an English draft, Apple's on-device model lists grammar and word-form fixes under the text, each with **Fix** (or **Fix all**). Nothing is applied until you click.

![The composer completing a word in gray, with the on-device suggestions panel under the draft](assets/completion.png)

<p align="center"><sub>Inline completion in gray, and the on-device suggestions panel under the draft.</sub></p>

- **⌘K English coach** — checks the draft: a score, a one-click corrected version, and why each mistake happened, including when it comes from Spanish. Optional; runs through **your own** `codex`, `claude` or `agy` CLI.
- **Reply mode** — attach the message you're answering (⌘⇧V), write your own idea in English or Spanish, and ⌘K suggests a reply that answers what was asked, the way it was asked.

The detail (every contraction fixed and never fixed, the capitalisation exceptions, the false friends, reply mode, a send that fails) is in [docs/features.md](docs/features.md).

### Beyond Claude Code

Select text in any app (or copy it, where the app won't share its selection, like Warp), then:

- **Right-click → Correct with TypeFlow** or **Translate with TypeFlow**, in apps that support macOS Services.
- **⌥⌘E** — correct it in the composer with the ⌘K check; ↵ copies the result. By default the selection is cut first, so ⌘V puts the correction in its place (a ⋯ setting).
- **⌥⌘K** — quick fix: only the corrected text, pasted over the selection.
- **⌥⌘T** — translate English ↔ Spanish in a small card under the selection, with ▶ and **Copy**.
- **⌥⌘R** — read it aloud in a small player.

The shortcuts cover apps without Services, like Warp and most Electron apps. Translation and the voices run on-device: free, and offline once the languages are downloaded ([how](docs/features.md#beyond-claude-code-translation-and-read-aloud)).

## Measured

Which model runs the ⌘K coach was measured, not guessed. Every setup got the same 4 real drafts (two typed with Spanish-shaped phrasing, one broken question, one dictated paragraph), 3 runs each, through the prompt and schema TypeFlow uses, and every output was read. From [docs/coach-benchmark.md](docs/coach-benchmark.md), 2026-10-07:

| Model | Median s | API $/check | Avg score it gave | Every output read |
|---|---|---|---|---|
| **Luna** (`gpt-6-luna`, Codex) | **5.7** | 0.0005 | 80 | Best: made the key fixes every run |
| Sol (`gpt-6-sol`, Codex) | 11.5 | — | 72 | Close to Luna, twice as slow |
| Haiku 5.5, low effort (`claude`) | 8.2 | ≈ 0.001 | 68 | Worse than Luna at every effort: kept the broken question in 8 of 9 runs |
| Apple on-device | 10.4 | free | 92 | Disqualified: slang rewrites, changed meaning |

- **Decision:** Luna is the default and Sol the deeper ⌘K-again check; no Apple provider. At this volume cost doesn't decide it; quality does.
- **The score is each model's own grade of the draft, not a quality measure:** Apple graded highest and wrote the worst corrections.

## Requirements

- **macOS 26 (Tahoe) or newer.** The build links Apple's `FoundationModels` framework (the on-device model behind the suggestions), which pins the deployment target to macOS 26.
- [Warp](https://warp.dev), with `claude` running in at least one tab.
- **Accessibility permission** (required) — to send keystrokes into Warp's Rich Input, read which tab is focused, and read a selection in another app. Granted on first launch.
- **Microphone permission** (optional) — only if you use dictation.
- Swift toolchain from current Xcode / Command Line Tools.

## Install

The proper way — a real, signed `/Applications` app you can Spotlight-search and auto-launch:

```bash
git clone https://github.com/michael-v17/typeflow.git
cd typeflow

# 1. one-time: a stable self-signed code-signing identity, so macOS keeps your
#    Accessibility/Microphone grants across rebuilds (click "Always Allow" on
#    the first build's codesign prompt)
./scripts/make-cert.sh

# 2. build the icon, then the signed .app: make-app.sh installs it to
#    /Applications and opens it (--no-install builds only the local bundle)
./scripts/make-icon.sh
./scripts/make-app.sh release
```

On first launch, grant **Accessibility** (System Settings → Privacy & Security → Accessibility → TypeFlow), and **Microphone** the first time you dictate. To launch automatically, add `/Applications/TypeFlow.app` to **System Settings → General → Login Items**.

**Dev mode** (quick iteration, no bundle): `swift run TypeFlow` — note that as a bare binary it won't have dictation or persistent permissions; use the `.app` for real use. `swift test` runs the unit tests.

## Usage

| Action | Shortcut |
|---|---|
| Open / close composer | **⌥Space** |
| Send prompt to `claude` (the coach's version, if one is showing) | **↵** (Enter) |
| Send as typed | **⌥↵** |
| New line | **⇧↵** (Shift + Enter) |
| Accept inline suggestion | **⇥** (Tab) |
| Check English / suggest a reply | **⌘K** |
| Reply to the copied message | **⌘⇧V** |
| Copy instead of sending | **⌘⇧C** |
| Clear everything (⌘Z brings the text back) | **⌘⇧⌫** or **Clear** |
| Read aloud | **⌥⌘S** |
| Switch between sending to Warp and copying | **⌘T** |
| Close the panel, then the composer | **⎋** (Escape) |
| Dictate | the **🎙** button (or your system dictation shortcut) |

The footer shows where ↵ goes (Warp → the focused tab), the draft's language, read aloud, the mic, and the main keys. The **⋯** menu holds the settings (Keep open after sending, Show on all desktops, Send to Warp, Tag sends for the learning log, …) and the full shortcut list. Sending always targets Warp's **frontmost** tab — switch sessions by clicking the Warp tab and the composer follows it. The shortcuts that work in any app are under [Beyond Claude Code](#beyond-claude-code).

## How it works

```mermaid
flowchart TD
    A["⌥Space<br/>floating composer"] --> B["Apple text stack<br/>autocorrect · completion · dictation"]
    B --> C{"⌘K?"}
    C -- "check" --> D["English coach<br/>your own claude, codex<br/>or agy CLI"]
    D --> E["Corrected draft<br/>score · changes · why"]
    E --> F["Send ↵"]
    C -- "as typed" --> F
    F --> G["Warp Rich Input<br/>opened with ⌃G, confirmed via Accessibility"]
    G --> H["claude in the<br/>focused Warp tab"]
```

Your pasteboard is saved and restored around each send, nothing is pasted until Warp confirms Rich Input opened, nothing is submitted until Warp has taken the text, and the composer follows the focused Warp tab by matching its window title (`WarpInspector`) to a detected `claude` session (`ProcessWatcher`).

What each source file does, the build helpers and the tests: [docs/source-layout.md](docs/source-layout.md).

## Roadmap

> [!IMPORTANT]
> **Status — v0.1.** Works end-to-end: composing with Apple text intelligence, word completion, contraction autocorrect, dictation, per-session drafts with live Warp-tab following, submission into Warp's Rich Input. Packaged as a signed, installable, login-launchable app. Known limits:

- [ ] Picker-driven tab switching (the dropdown swaps the draft but doesn't switch the Warp tab yet — AX traversal is the next step)
- [ ] A send while a plain shell tab is in front isn't caught: ⌃G gives the same signal there as over `claude`, so the prompt would be pasted into the shell
- [ ] Foundation Models phrase mode (wired, dormant — word completion is the active engine)
- [ ] Beyond Warp: other agents/terminals (Warp's Rich Input is the integration point — see [warp#8579](https://github.com/warpdotdev/Warp/issues/8579))
- [ ] Proper distribution (currently self-signed; fine for personal use)

## Why this exists

If you spend hours a day writing prose-heavy prompts to Claude Code, doing it in a terminal that bypasses Apple autocorrect is friction you stop noticing but never stop paying. Safari, Notes, Mail, the ChatGPT app — all give you the full Apple writing stack. Your terminal, where you do the most language-dense work of your day, gives you nothing. TypeFlow gives that stack back, scoped to the moments you're talking to an AI agent.

## Privacy

TypeFlow makes **no network calls of its own and collects nothing**. A prompt you send goes into your own Warp (or tmux), nowhere else. **The ⌘K coach is the exception, and only when you ask for a check:** it hands your draft, the message you're answering and its screenshot to your own `codex`, `claude` or `agy` CLI, with your login, so they reach that provider. ⌥⌘K does the same with the selected text. No API keys are shipped and no endpoints called. The screenshot is deleted after the check and never logged. `agy` has no private mode, so Antigravity keeps each check in its own conversation history; the other two don't. Translation and read aloud use Apple's on-device frameworks. Another app's selection is read via Accessibility or a clipboard-restoring ⌘C.

An optional local learning log is compiled in but stays **completely inert** unless configured on your machine; its send tags are **off by default**. [Details](docs/features.md#the-learning-log-and-its-send-tags).

## License

[MIT](LICENSE) © 2026 michael-v17
