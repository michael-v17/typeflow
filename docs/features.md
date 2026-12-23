# Features in detail

The README's [Features](../README.md#features) list is kept short. The reference detail is here.

## Contraction autocorrect

Fixed as you type, on a word boundary, in any draft language: `dont`, `doesnt`, `didnt`, `isnt`, `wasnt`, `arent`, `werent`, `havent`, `hasnt`, `couldnt`, `wouldnt`, `shouldnt`, `im`, `ive` (plus a lone `i` → `I`). `cant`, `wont`, `ill`, `id`, `its`, `were`, `well`, `hell` and `shell` are real words, so they're never auto-fixed: the right form depends on the sentence, and the spell checker and the suggestions panel can still point them out.

## Sentence starts capitalized

`give me` → `Give me`, `done. it works` → `done. It works`, and `i'm` / `i've` / `i'll` / `i'd` → `I'm`…, once the word is typed. Only a plain lowercase word, so `--force`, `readme.md` or `iOS` stay as typed; not after `e.g.`, `etc.`, `...` or `:`; ⌘Z undoes it.

## Sending into Claude Code, and when it fails

↵ hands the prompt to Warp's Rich Input in the focused tab, which submits it to `claude`. Nothing is pasted until Warp confirms Rich Input opened. If it doesn't open, nothing is typed anywhere: the composer keeps the text and shows **"Couldn't open Warp's input — text kept"** with a **Copy** button. **If Warp is slow or frozen,** the composer waits up to 5 seconds at each step for it, and presses ↵ only after Warp has taken the prompt. Past that it stops and keeps your text: "Warp isn't responding — text kept" (nothing was typed) or "Not submitted — check Warp's input" (the prompt may still appear there, unsent). Your own clipboard comes back only once Warp can't paste it by mistake.

**claude inside tmux:** Warp doesn't recognize claude there, so ⌃G would open claude's external editor (vi) instead of Rich Input. TypeFlow gives the prompt to tmux instead, which pastes and submits it in the pane that the front tab shows. Your pasteboard isn't touched. If it isn't certain which claude is in front, nothing is sent: the prompt is copied, Warp comes to the front, and the footer says **"✓ Copied, not sent — ⌘V in tmux"**. The front tab is recognized by the window title tmux sets, so keep tmux's `set-titles` on and a `set-titles-string` that names the session and the pane's title, as the default does; otherwise you get the copy. If tmux takes the prompt but not Enter, the composer keeps the text and says **"In tmux, not submitted — check there"**. Only tmux's default server is seen (not `tmux -L`).

## On-device suggestions

While you pause on an English draft, Apple's on-device model (Foundation Models) lists grammar and word-form fixes under the text, each with **Fix** (or **Fix all**). Nothing is applied until you click. Fixes land on whole words only, and a plural noun isn't made singular unless the sentence calls for it.

## ⌘K English coach

Checks the draft before you send: a score, grammar and usage fixes with a one-click corrected version (tracked as editable colored changes), and why each mistake happened, including when it comes from Spanish. It also catches single-word Spanish false friends used with their Spanish meaning (actually = actualmente, eventually = eventualmente, assist = asistir, …). Runs through **your own** `codex`, `claude` or `agy` CLI; which model runs it by default was [measured](coach-benchmark.md). Optional — everything else works without it.

A draft that is mostly Spanish is only translated, which is faster. Press ⌘K again for the full version with the explanation.

Each change shows your words next to the right ones, with only the words that differ in color, and the reason in gray. The most important come first, up to 12; past five, the list scrolls. **Main lesson** below them is the one lesson most worth remembering from that check: a phrase from your corrected text, when to use it, and why.

**Clear** (⌘⇧⌫, in the top row) empties the composer: your text, its corrections and the message you're answering. ⌘Z brings the text back.

**Explanations on the right** (⋯ menu, off by default): the draft and the corrected version stay on the left, and the changes, the tip and the focus go in a column beside them, so a wide, low window shows it all. Under 700 points wide, everything stays in one column.

## Reply mode

Attach the message you're answering (⌘⇧V or **Reply to copied message**; a copied screenshot works too), write your own idea in English or Spanish, and ⌘K suggests a reply that answers what was asked, the way it was asked.

## Beyond Claude Code: translation and read aloud

The shortcuts cover apps without Services, like Warp and most Electron apps. Translation (Apple's Translation framework) and the voices run on-device: free, and offline once English and Spanish are downloaded (System Settings → General → Language & Region → Translation Languages).

## The learning log and its send tags

An optional local learning-log integration (for an English-practice corpus) is compiled in but stays **completely inert** unless it's explicitly configured on your machine (the `WingmanEnglishConfig` default or `$WINGMAN_ENGLISH_VAULT`). Its companion setting, **Tag sends for the learning log** (⋯ menu, **off by default**), starts each prompt sent to Warp with a short tag the learning-log hook reads: `;;tf ` sent as written, `;;tf+ ` the coach's version, `;;re ` a reply, `;;v ` dictated. Off, the text reaches Warp exactly as written. Copies (⌘⇧C) never carry a tag.
