---
title: Ledger — comrade's design system
status: active
summary: The dark press-ledger visual language (tokens, fonts, masthead, border devices, transcript/composer/rail anatomy) plus the structural laws that bind every build touching the chat surface.
---

# Ledger — comrade's design system

The comrade UI is a dark press-ledger: a newspaper front page carrying an AI Q&A. Source of record is the doop canvas zn95hjMOAC (decisions saved in canvas memory) with frame dumps in the repo's `tmp/ledger-{desktop,tablet,phone}.html`; this guide carries the durable rules so view work never needs the canvas.

## Tokens and fonts

`--press-dark:#241f15 --ground:#2b2519 --panel:#332c1e --hairline:#4a4130 --newsprint:#f1e9d4 --newsprint-dim:#d6c9a8 --ink:#241f15 --red:#e8432a --red-text:#f0603f --red-deep:#b53422 --gold:#d9a441 --kiosk:#a89a7d --lightline:#8a7c5e --shadow:#0d0a06`

Three voices only: **Oswald** 400/500/600 (wordmark, Ask button, chip names), **Source Serif 4** (tagline italic, questions, answers, composer input), **JetBrains Mono** 400/500 (every label, chip, edition line, index number). Serif = the reading voice; mono = the machine voice; Oswald = the press voice.

## Anatomy

- **Masthead band:** red bg, `18px 32px 16px`; "COMRADE ★" Oswald 600 33px uppercase in `--ink` with a white 20px star svg; right side the edition band (mono 9.5px, tracking .14em, uppercase) — a steady colophon on every page: the date + "morning/afternoon/evening dispatch", never the conversation title (the title-swap behavior was retired 2026-11-14; `#edition-band` remains the band's id).
- **Sub-band:** `10px 32px 12px`; italic serif 13px tagline; right links mono 9px kiosk uppercase. Bottom edge is the **Scotch rule**: a 5px no-repeat bottom background gradient — `linear-gradient(rgba(168,154,125,.55) 0 1px, transparent 1px 3px, var(--lightline) 3px 5px)`.
- **Desk:** grid `1fr 260px 190px`, three absolute background layers — the sheet (transcript ground, vertical gradient `#3b321f → #31291a 220px` with inset highlights and a `rgba(74,65,48,.4)` frame), the sources well (crosshatch of two repeating-linear-gradients over `#1f1b12`, no border, recessed by inset edge shadows), and the 2px red spine at `left:32px`, opacity .55.
- **Transcript:** question cell `16px 28px 0 64px`, answer cell `0 28px 18px 64px`; node squares 13×13 on the spine — red for the current turn, gold for older; turn labels mono 9.5px .16em uppercase kiosk with a red-text ▼ who-mark; question serif 15px/1.5 `#ece1c6`; tool chips mono 9.5px kiosk ("— searched for: *query*", variable in newsprint-dim); answer serif 15px/1.66 newsprint, p+p gap 9px; `code` mono 11.5px gold on `rgba(217,164,65,.08)`; stats line mono 9px kiosk under an INVERTED scotch rule with a gold ● dot.
- **Margin note cards** (col 2, same grid row as their turn's answer): the shadowed-card device — bg `linear-gradient(180deg,#37301f,#2a241a 18px)`, no border, layered drop shadows `2px 3px 4px rgba(0,0,0,.45)` + `5px 9px 16px rgba(0,0,0,.35)` with inset top/side highlights; note number mono 10px 500 red-text, note lines mono 9.5px/1.7 kiosk. They hold the turn's sources (union of its per-paragraph resolutions). Resolved `[n]` markers ride the answer text itself as gold mono superscripts (`c-cite`, both twins, click flashes the matching line); a card line carries a number ONLY if that number exists as a superscript in the answer — footer-fallback sources render numberless, and a numbered line closes the card.
- **Composer:** outer strip on press-dark with a top scotch rule; inner bar on `--panel`; attach segment 34px wide with a hairline right border and 13px paperclip svg; textarea serif 13.5px/1.5 newsprint; mode buttons mono 9.5px uppercase kiosk with hairline left borders — the ACTIVE mode reads newsprint on `rgba(232,67,42,.16)` with `inset 0 -2px 0 var(--red)`; Ask button red bg, newsprint text, Oswald 600 12px .12em uppercase.
- **Right rail (190px, full height):** press-dark, left edge `inset 1px 0 0 rgba(168,154,125,.22)`; recents index rows with a 2px transparent left border — active row gets the red border + `rgba(232,67,42,.10)` bg; rail foot (top scotch rule) carries the identity chip (Oswald 500 12px uppercase newsprint with gold ●), the Edit / Step Out / Party Line links (mono caps, gold with a dotted underline — dotted = in-app action, solid = content link), and the A−/A+ links (plain, flush to the rail edges, 11px). The left sidebar and its drag-resize divider are retired.

## Border devices

- Scotch rule (above) for masthead sub-band and any band foot; inverted variant for the stats line.
- Shadowed note card for margin notes.
- Recessed well (inset edge shadows, no border) for the sources column.
- Losers, do not reintroduce: reeded masthead band, Oxford double rule, doubled ad box.

## Laws that bind the build

The UI's physical laws — the contracts every view, helper, and Stimulus controller keeps. When code and this guide disagree, fix one or the other in the same commit. (Merged from the former `docs/design.md`, 2026-11-29.)

### The fixed shell

`application.html.erb` is a fixed `inset` shell: the document never scrolls. The transcript panel scrolls internally; the composer is a shell footer. All scrolling — the stream reader's autoscroll pinning, jump-to-latest, every scroll target — aims at the transcript panel, never `window`.

Why: every document-scroll state on iOS Safari becomes a bug class of its own — dead scroll, pan-on-focus, scroll carry across the landing-to-show Turbo.visit. The shell keeps scrolling where the app owns it.

### Sizing from the visual viewport

No `100vh`-family unit sizes a full-height surface in this app. Each of `vh`, `svh`, and `dvh` lies in a different URL-bar and keyboard state, and iOS Safari ships no `interactive-widget` (expected in Safari 27.1), so the meta viewport hint is inert where it matters most. Worse, iOS scrolls the window itself on focus even when nothing is scrollable, and never reverts it.

The shell therefore sizes itself from `visualViewport.height` — see `app/javascript/controllers/visual_viewport_boot.js` — and pins `window.scrollY` to 0 around focus.

The measured evidence (iPad Safari 26, via a `?vvdebug` readout that never shipped):

- Keyboard closed: `vv.height == innerHeight == shell == 875`.
- Keyboard open, pre-fix: `scrollY=69` — iOS scrolled the window on focus and left it there, dragging fixed content out from under the chrome. `vv.offsetTop=0`: never a visual-viewport pan.
- Keyboard open, post-fix: `vv.height=806`, shell `806px`, `scrollY=0` held by the pin.
- URL-bar states move the "full" height too (875 expanded, 932 collapsed) — which is exactly why every viewport unit lied, each in a different state.
- The keyboard's floating accessory bar appears a beat before the viewport resize fires: the shell lags one frame and catches up. A self-healing transient, not a bug — nothing page-side can detect the bar directly.

The debugging lesson generalizes: viewport state is won with numbers, not pixels — one readout capture beat a dozen screenshot round-trips.

### The twin-render contract

A turn exists twice: the client render built by `stream_reader_controller.js` while streaming, and the server render in `_message.html.erb` that replaces it when the post-first-reply Turbo.visit swaps the page. The two must stay pixel-identical — same elements, same classes, same text — or one side of the swap shows something the other doesn't.

Anything state-bearing must be born identically in both renders. It has bit twice: the title spacer (2026-10-23), the empty tool-notes wrapper (2026-10-24). Drift never fails loudly; it shows up after the visit, on one side only.

### Styling: `c-` component classes

When the server render and its client twin build the same element, their class lists cannot share a constant across languages — and hand-kept copies drift silently. Shared styling for twin elements lives in `app/assets/tailwind/application.css` under `@layer components`, as a house-defined class prefixed `c-` (e.g. `c-turn-log`, `c-shell`). The rationale comment rides the definition; state classes like `hidden` and toggle marks ride the call site, never the definition. One-off styling stays inline; within one language, a repeated string stays a constant.

### Comrade-specific bindings

- iOS composer floor: composer input `font-size: max(1rem, 16px)` — the frame's 13.5px is raised to the floor in the build.
- Visual layer only: the agent loop, wire events, and steering/retry machinery are untouched by design work.
- Responsive targets: tablet = two-column grid, NO right rail; phone = single column with iOS safe-area insets.
