---
title: A Field Guide to Markdown
date: 2026-12-13
tags: [reference, typography]
author: Folio
---

# A Field Guide to Markdown

*Every element this viewer renders, on one page — so you can judge the type, the spacing and the theme against real content.*

## Text & inline

Body copy is set in Newsreader at 17 pt with a 1.6 line height, about 70 characters to the line. Paragraphs are separated by space, not indents, the way most notes are written.[^1]

Inline: **bold**, *italic*, ~~struck~~, `code`, [a link](https://example.com), ==highlighted== and H<sub>2</sub>O / x<sup>2</sup>.

Copy your review with <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>C</kbd>

## Lists

- Type first, chrome last.
- One document, one window.
  - Nested items step in by one em.
  - Each level gets a quieter marker.
    - A third level, for outlines and meeting notes.
      - A fourth level — about as deep as real documents go.
  - Back out to the second level.
- Shortcuts over menus.

1. Open a file, or drop it on the dock icon.
2. Read. The rail darkens as you go.
   1. Hover a bar to see its section name.
   2. Click a bar to jump there.
      1. The page scrolls in 200 ms.
      2. The heading flashes once so you land on it.
3. Comment where something needs to change.

- [x] Pick a default theme
- [ ] Ship version 1.0
  - [x] Quick Look extension
  - [ ] Footnote popovers
  - [ ] Export to PDF

## Quotes & callouts

> Software should get out of the way of the words.
>
> — a note to self

> “Quiet is a decision about when each thing appears.”

> [!NOTE]
> Callouts use GitHub alert syntax: > [!NOTE], > [!TIP], > [!WARNING].

> [!WARNING]
> Remote images load only after you allow them for this file.

## Code

```swift
// Render a file with the reader's theme
import SwiftUI

struct Reader: View {
  let url: URL
  var body: some View {
    MarkdownView(contentsOf: url)
      .theme("paper")
  }
}
```

## Tables

| Theme | Ground | Text | Contrast |
|---|---|---|---:|
| Paper | `#FFFFFF` | `#1C1B19` | 17.1 : 1 |
| Sepia | `#F4ECDD` | `#2B2219` | 13.9 : 1 |
| Night | `#161514` | `#EEEAE3` | 15.2 : 1 |
| Dusk | `#14182B` | `#E6EAF3` | 14.6 : 1 |

## Images

![Fig. 1 — Images span the text column and take a centred italic caption from their alt text.](../icons/icon_512x512@2x.png)

![](./diagrams/flow.png)

## Math

Inline math sits in the line, like $E = mc^2$ or the golden ratio $\phi \approx 1.618$. Display math centres with its equation number:

$$
\int e^{-x^2}\,dx = \sqrt{\pi}
$$

#### Collapsible

<details>
<summary>Front matter (4 fields)</summary>

title, date, tags and author feed the meta line above the title.

</details>

---

[^1]: Footnotes collect here and open as a popover when you hover the marker.
