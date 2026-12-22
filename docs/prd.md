# Folio — PRD

A minimal, beautifully typeset Markdown reader for macOS, with a local review mode: read a document, mark it up with comments and suggested edits, then copy the marked-up Markdown to paste back into an LLM.

Design source: `markdown-viewer-mac.pen` (frames: `Folio — Read`, `Folio — Appearance`, `Ink — Light`, `Ink — Dark`, `Review 1–4`, `Folio App Icon`).

---

## 1. Problem

Markdown files (notes, specs, LLM output) open in editors or IDEs full of chrome. Reviewing an LLM-written document means copying text back and forth and describing locations by hand ("in the second paragraph…").

## 2. Goals

1. Open any `.md` file and read it like a well-set book page, with nothing else on screen.
2. Adjust the reading column (four widths) and zoom without losing your place.
3. Show reading position at a glance without a scrollbar.
4. Let the user comment on and suggest edits to any passage, locally, without changing the file.
5. One action copies the whole document with all comments and edits inline, ready to paste into an LLM.
6. Follow macOS light/dark automatically, with a manual override and a choice of colour themes.

### Non-goals (v1)

- A source editor or split view. Editing happens in place on the rendered page (§16).
- Sync, accounts, collaboration or sharing.
- Calling an LLM from inside the app.
- File browser / library sidebar (one document, one window).
- Plugins, custom CSS, export to PDF/HTML (later).

## 3. Users

- People who read and review Markdown daily: product, design and engineering folks working with LLM-generated specs, notes and docs.
- Primary flow: LLM writes a doc → user opens it in Folio → reviews with comments → copies changes → pastes back to the LLM.

## 4. Platform & tech

- macOS 14 Sonoma or later, native SwiftUI app, Apple Silicon + Intel.
- Markdown parsing: GitHub Flavored Markdown (e.g. `swift-markdown` / cmark-gfm). Math via a native renderer (e.g. SwiftMath) or KaTeX in a WebView if rendering is web-based.
- Document-based app: opens `.md`, `.markdown`, `.mdown`, `.txt` (as Markdown). Registers as a viewer for `.md` in Finder.
- Live reload: re-render when the file changes on disk; keep scroll position.
- Optional later: Quick Look extension.

---

## 5. Window & header

Design: `Folio — Read`.

- Standard macOS window, **no separate toolbar or title bar band**. One merged header row (52 pt) sits over the page:
  - Left: traffic lights.
  - Centre: file name (Inter 12, muted).
  - Right: the **Appearance** button. Review actions sit at the bottom right (§11.4).
- The header has no fill or divider; content scrolls under it with a soft fade from the page colour.
- Bottom of the window fades the content into the page colour.
- No status bar.

## 6. Reading view

Design: `Folio — Read`, `Ink — Light`.

- Single centred text column, **560–620 pt wide** (≈70 characters per line), generous side margins. Column re-centres as the window resizes; minimum window width keeps the column readable.
- Typography (default):
  | Element | Font | Size / line height | Notes |
  |---|---|---|---|
  | H1 | Newsreader 500 | 48 / 1.05, tracking −0.9 | |
  | Lede (first paragraph after H1, if italic) | Newsreader Italic | 21 / 1.45 | |
  | H2 | Newsreader 500 | 28 (24 in short docs) | 22 pt space above |
  | H3 | Newsreader 500 | 21 | |
  | H4 | Inter 600 | 12, tracking +1, uppercase | |
  | Body | Newsreader 400 | 17 / 1.6 | paragraphs separated by space, no indent |
  | UI labels, meta | Inter | 11–13 | |
  | Code | JetBrains Mono | 13–14 | use IBM Plex Mono where ligatures would change meaning |
- Meta line above H1 (from front matter or file dates): date · reading time · tags.

## 7. No Source mode

Removed: Folio is a reader, not an editor, and a Read / Source switch confused more than it helped. To see the raw Markdown, open the file in an editor.

## 8. Progress rail

Design: left edge of every reading frame.

- A vertical stack of thin horizontal bars at the left edge of the window, **one bar per block-level section** (heading or group of paragraphs). Bar length reflects the size or level of the section (headings longer).
- States: **read** = ink colour, **current** = accent colour, longer (28 pt) and 2 pt tall; **unread** = faint colour.
- Next to the current bar: section name (Newsreader Italic 13, accent) + percentage read (Inter 10, muted).
- The main sections (the highest heading level used more than once) keep a faded label (accent, ~45%), spaced so labels never collide; the current and hovered sections win.
- Labels truncate with "…" before the text column. The whole rail shows a pointer cursor.
- Hover a bar → show its section name. Click a bar → smooth-scroll (~200 ms) to that section; the heading flashes once.
- When a review exists, an accent dot (5 pt) sits next to each bar that contains a comment.
- One **reading line**, just below the header (100 pt from the top), drives everything: the current section is the one at that line, and clicking a bar or a comment card scrolls its target to it, so the rail always marks what you jumped to.
- Open question: always visible vs. fade in while scrolling and fade out after ~1.5 s idle.

## 9. Supported Markdown

Design: `Ink — Light` (reference document showing every element).

- Headings H1–H6.
- Inline: bold, italic, strikethrough, inline code (pill tinted with the theme colour at ~10%, with side padding), links (accent, underlined), `==highlight==`, sub/superscript, `<kbd>` keys (key-cap style).
- Lists with **tight spacing (2 pt between items)** and nesting up to 4+ levels:
  - Bullets: level 1 `—` (accent), level 2 `◦`, level 3 `·`, level 4 `–` (muted). Indent 26 pt per level.
  - Ordered: `1.` → `a.` → `i.`; markers in Inter 13; text aligns past the widest marker.
  - Task lists: 15 pt rounded checkboxes; checked = accent fill + white check, text muted and struck through; nesting supported.
- Blockquote: 2 pt left rule, italic serif, optional citation line.
- GitHub alerts: `> [!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]` → tinted card with icon + label in accent.
- Code blocks: rounded card, header with language label and **Copy** button, line numbers (never selected or copied: a text copy gives just the code), syntax highlighting (keywords accent, strings green, comments muted).
- Tables: header in small uppercase Inter, thin accent rule under header (0.75 pt, 60%), hairline row dividers, numeric columns right-aligned, monospace for code-like cells, 18 pt of space after.
- Images: full column width, 6 pt radius, centred italic caption from alt/title. Missing image → dashed placeholder with icon, path and "File not found next to this document". Remote images load only after the user allows them for that file.
- Math: inline `$…$` and display `$$…$$`, display math centred with optional equation number.
- Footnotes: superscript marker; notes collected at the end; hover marker shows a popover.
- Horizontal rule: centred `⁂`.
- `<details>` / collapsible: bordered row with chevron, collapsed by default.
- YAML front matter: hidden; title/date/tags feed the meta line.

## 10. Appearance & themes

Design: `Folio — Appearance`, `Ink — Light`, `Ink — Dark`.

- **Appearance button** ("Aa" icon, 26 pt) at the far right of the header opens a popover:
  - **Appearance**: segmented `Auto | Light | Dark`. **Auto is the default** and follows macOS. Caption under it: "Following macOS · Light right now".
  - **Theme**: 5 swatches, each split light/dark with an accent dot: **Ink** (default), Moss, Tide, Blush, Lilac. Selected swatch has an accent ring.
  - **Text size**: Small 90%, Normal 100%, Large 115% (default), Larger 130%, each drawn as an "A". Scales the text inside the same column; ⌘+/⌘− scale everything.
  - **Width**: four column widths, Kindle style: Narrow 500, Normal 600 (default), Wide 740, Wider 900 pt, each drawn as a small page. Never wider than the window allows.
- Also available in the menu bar: View → Appearance → Auto / Light / Dark, View → Theme → ….
- Settings persist globally (not per file).

### Colour tokens

Every theme defines the same 13 roles. Ink light/dark:

| Token | Ink Light | Ink Dark | Use |
|---|---|---|---|
| desk | `#EFEEEA` | `#0A0A0B` | area around the page (if shown) |
| page | `#FFFFFF` | `#161514` | window / page background |
| ink | `#1C1B19` | `#EEEAE3` | headings, primary text |
| body | `#3A3833` | `#C9C4BA` | paragraph text |
| mute | `#8A877F` | `#7F7A71` | meta, captions, secondary UI |
| faint | `#DCD9D2` | `#34322F` | unread rail bars, borders |
| accent | `#B4442C` | `#E8906F` | links, markers, current bar, primary button |
| codebg | `#F5F4F0` | `#1E1D1B` | code blocks, callouts, inline code |
| line | `#E8E6E1` | `#2A2826` | hairlines, table rows |
| hilite | `#F7E9AE` | `#5B4A1C` | `==highlight==`, comment highlights |
| str | `#3E7B4F` | `#9CC59A` | code strings |
| switchbg | `#F2F1ED` | `#232220` | segmented control track |
| seg | `#FFFFFF` | `#3A3835` | selected segment |

Other themes (light / dark — page, ink, accent):

| Theme | Light page / ink / accent | Dark page / ink / accent |
|---|---|---|
| Moss | `#F3F5EF` / `#1E2A1F` / `#C0522F` | `#151C17` / `#E4EBE0` / `#E68A62` |
| Tide | `#F2F6F9` / `#14202B` / `#1F5FD1` | `#0F1620` / `#E3EBF3` / `#6FA2FF` |
| Blush | `#FBF2F0` / `#2A1517` / `#B0254A` | `#1C1213` / `#F3E6E4` / `#F27B98` |
| Lilac | `#F6F4FA` / `#1D1830` / `#5B3FD0` | `#15121F` / `#EAE6F5` / `#A796FF` |

(Full 13-role values for every theme are in the `.pen` file variables, theme axis `theme`.)

## 11. Review mode (comments, edits, copy changes)

Design: `Review 1 — Select text` → `Review 4 — Copy changes`.

### 11.1 Select
- Selecting text shows a floating dark toolbar above the selection: **Comment `C`** and **Suggest edit `E`**.

### 11.2 Comment
- The selection turns into a yellow highlight (`hilite`).
- A comment composer opens in the **right margin**, aligned with the highlight: numbered badge, quoted excerpt, text field, **Esc** to cancel, **Return** to save (⇧↵ or ⌘↵ for a new line).

### 11.3 Suggest edit
- Opens an inline field prefilled with the selected text. Saved edits render inline as ~~old~~ (muted, struck) followed by new text (accent, underlined).

### 11.4 Reviewing
- Each comment: highlight in text + small numbered accent badge at the end of the highlight + card in the right margin ("You · just now", comment text). Cards stack without overlapping and stay aligned to their highlight.
- Rail shows a dot next to sections with comments.
- The bottom-right corner of the window shows **"3 comments · 1 edit"**, **Copy changes…** (plain accent text) and a trash icon, right-aligned with the header controls (18 pt from the window edge). The card column lines up with them too.
- Click a card → scroll its highlight to the reading line and edit it; hover → emphasise the pair and show an **×** that deletes it.

### 11.5 Copy changes
- **Copy changes** opens a small popover: one line saying what is copied, a monospace preview of the clipboard text and a **Copy** button (Return). Copying closes it and the header file name reads "Copied 3 comments · 1 edit" for ~1.5 s.
- **⇧⌘C** (Edit menu) copies straight away, without the preview.
- The text starts with a fixed prompt: "Revise using my comments. Keep my voice and leave unmarked text alone."
- Marks use CriticMarkup:
  - Comment: `{==highlighted text==}{>>comment<<}`
  - Edit: `{~~old~>new~~}`
- The trash icon asks inline ("Clear all? Clear · Cancel", gone after ~4 s); clearing can be undone with ⌘Z.

### 11.6 Storage
- Reviews are saved locally in Application Support, keyed by the file's path + content hash. Reviewing never modifies the `.md` file; only Edit mode (§16) writes it.
- If the file changes on disk, re-anchor comments by text match; comments whose text can't be found move to an "Unanchored" list at the top of the margin.
- **Clear review** deletes all comments and edits for that file (with undo).

## 12. Keyboard shortcuts

| Action | Shortcut |
|---|---|
| Comment on selection | C (with selection) |
| Suggest edit on selection | E (with selection) |
| Save comment / edit | Return |
| Cancel composer | Esc |
| Copy changes | ⇧⌘C |
| Open | ⌘O |
| Find | ⌘F |
| Zoom text | ⌘+ / ⌘− / ⌘0 |
| View / Edit | ⌘E |
| Bold / Italic / To-do (Edit mode) | ⌘B / ⌘I / ⌘T |
| Nest / un-nest list item (Edit mode) | Tab / ⇧Tab |

## 13. App icon & identity

Design: `Folio App Icon`.

- Name: **Folio**. Wordmark: Newsreader 500.
- Icon: Newsreader Italic lowercase **f** in Paper `#F7F5F0` on Rust `#B4442C`, macOS squircle on the standard grid (824 pt squircle in a 1024 canvas), soft drop shadow, subtle inner highlight.
- Variants: Default (rust), Dark (tile `#1E1C1B`, f `#E2785A`), Tinted/Clear (system tint).
- Sizes: 16, 32, 128, 256, 512 @1x and @2x, plus 1024 master for Icon Composer.
- Document icon for `.md` files: white page with folded corner, app icon in the centre, "MD" label in accent.

## 14. Acceptance criteria (v1)

1. Double-clicking a `.md` file in Finder opens it in Folio with the reading view, Ink theme, matching the system appearance.
2. Every element in the reference document (`Ink — Light`) renders as designed in both light and dark.
3. Changing theme, zoom or width on a 5,000-word document keeps the same passage on screen.
4. The progress rail reflects scroll position, and clicking a bar jumps to that section.
5. Appearance popover switches Auto/Light/Dark and theme instantly; choice persists across launches.
6. A user can add, edit and delete comments and suggested edits; they persist after quitting and reopening the file.
7. ⇧⌘C copies valid CriticMarkup (or notes-at-end) that reproduces the original document exactly when marks are removed.
8. The source `.md` file's bytes are unchanged after any review activity, and after anything done in View mode.

## 15. Open questions

1. Progress rail: always visible or only while scrolling?
2. Comment threads / replies — needed, or single comments only?
3. Per-file theme override, or global only?
4. Rendering engine: native SwiftUI text layout vs. WKWebView (affects math, tables and selection behaviour).

## 16. Editing in place

The page stays rendered while you edit: no source view, no box, no layout shift. Click anywhere and type, the way a word processor works; the Markdown syntax stays hidden and is written for you.

- **View | Edit** switch in the header, left of **Aa**, with **⌘E** shown beside it. View is the default; C and E review shortcuts work only in View.
- Every keystroke is made to the Markdown source at the caret's source offset, then the page re-renders with the caret in place. Typing at the end of bold or italic text stays inside it.
- Text that doesn't come from the source as-is (list markers, math, footnote numbers, images, code line numbers) can't be typed into. Text whose rendered form doesn't match its source is locked rather than edited in the wrong place.
- **Lists:** `- ` or `1. ` at the start of a line starts a list. Return continues the list (next number, a new `[ ]` for to-dos); Return on an empty item moves it out a level, then out of the list. Tab nests an item under the one above, ⇧Tab moves it out. Backspace at the start of an item, heading or quote turns it into a paragraph.
- **To-dos:** ⌘T turns the selected lines into to-dos, or back into plain items. Clicking a checkbox ticks it.
- **Paragraphs:** Return splits a paragraph; at the start of a block it adds an empty paragraph above. Empty paragraphs stay on screen while editing, though Markdown stores them as blank lines.
- **Bold / italic:** ⌘B and ⌘I wrap the selection in `**` / `*`, or unwrap it.
- **Undo:** ⌘Z / ⇧⌘Z; a run of typing undoes in one step.
- **Saving:** the file is written half a second after the last edit, on leaving Edit mode and on closing the window. A change made by another app reloads as before.
- **Caret:** Folio draws its own, as tall as the text at the caret, not the line with its spacing.
