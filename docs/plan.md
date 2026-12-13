# Folio — build plan

Spec: `docs/prd.md`. Mockups: `docs/screenshots/`. Release and website setup copied from Reel (`~/Code/art-studio/video-editor`).

## Decisions (2026-12-13)

- macOS 14+, Apple Silicon and Intel. No Liquid Glass: flat paper look as in the mockups.
- Fully native. The page is an AppKit `NSTextView` (TextKit 1, so `NSTextTable` and custom text blocks work) wrapped in SwiftUI; SwiftUI can't report text selections on macOS 14, and review mode needs them. Everything around the page is SwiftUI.
- Markdown: `swift-markdown` (cmark-gfm). Extras it lacks (front matter, `==highlight==`, alerts, math, footnotes) are handled in the renderer.
- Math: SwiftMath, rendered into text attachments.
- Not sandboxed, so live reload and images next to the file need no prompts.
- Open source at github.com/umate/folio, notarized zip on GitHub Releases, landing page at folio.artstudio.dev (Cloudflare Workers).
- PRD open questions: rail always visible (faint, brighter while scrolling); review prompt global; single comments, no replies; theme global.
- Bundle ID `com.art.Folio`. Fonts bundled: Newsreader, Inter, JetBrains Mono (all OFL).

## Milestones

Each ends with a build and a screenshot compared against the mockup.

1. **Scaffold** — XcodeGen spec, Makefile (`install`, `test`, `release`, `site`), fonts, icon, `.md` document type. Double-clicking a `.md` opens a window.
2. **Reader** — header (file name, Read/Source switch, Appearance button), centred 560–620 pt column, typography table from PRD §6, meta line from front matter, 5 themes × light/dark, Appearance popover, ⇧⌘L, View menu, settings persisted. Live reload keeping scroll.
3. **Every element** in `Ink — Light`: lists (markers per level, 2 pt spacing), task lists, blockquote, alerts, code blocks (header, copy, line numbers, highlighting), tables, images (+ missing placeholder), math, footnotes, `⁂` rule, `<details>`, highlight, kbd, sub/sup.
4. **Source toggle and rail** — ⌘R keeps the same passage, tinted syntax marks; rail bars per section, current/read/unread, hover name, click to jump.
5. **Review mode** — selection toolbar (C / E), comment composer in the right margin, suggested edits inline, cards aligned to highlights, header count + Copy changes ⇧⌘C, CriticMarkup / notes-at-end, review prompt, storage in Application Support keyed by path, re-anchoring, Clear review with undo.
6. **Ship** — `make release VERSION=1.0`, README, landing page, `make site`.

## Checking work

`make test` renders windows offscreen to `/tmp/folio-snapshots` (window and full page, light and dark) for comparison with `docs/screenshots/`, and checks that ⌘R keeps the same passage. `ReviewFlowTests` runs select → comment → edit → copy → clear/undo on `docs/samples/field-notes.md` and saves `review-*.png` for comparison with the `Review` mockups. `docs/samples/markdown-reference.md` is the `Ink — Light` reference document.

## Status

- [x] 1 Scaffold
- [x] 2 Reader
- [x] 3 Every element (remote images show a placeholder; an "allow for this file" action is still to do)
- [x] 4 Source and rail
- [x] 5 Review mode (Read mode only; the edit composer sits in the margin like the comment one; marks can't overlap)
- [ ] 6 Ship
