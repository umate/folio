# Folio

A quiet Markdown reader for macOS. Open a `.md` file and it reads like a well-set book page, not a code editor. When something needs to change, comment on it or suggest an edit, then copy the whole review as one Markdown block to paste into an LLM or send to the writer.

![Folio reading a document](docs/readme/reader.png)

## Reading

- One centred column in Newsreader, with the window chrome reduced to a file name and an **Aa** button.
- Five themes (Ink, Moss, Tide, Blush, Lilac), each in light and dark, plus four text sizes and four column widths. Settings persist.
- A progress rail on the left: one bar per section, labels for the main headings, click to jump.
- Every common element: tables, task lists, callouts, footnotes, math, `<details>`, and code blocks with language labels, line numbers and a Copy link. Line numbers are never copied.
- Reloads live when the file changes on disk, keeping your place.

![Dark theme](docs/readme/reader-dark.png)

## Editing

Press **⌘E** or click **Edit** in the header, then click anywhere and type. The page stays as it is; Folio writes the Markdown for you. Type `- ` or `1. ` to start a list, **⌘T** for a to-do, Tab to nest, **⌘B** / **⌘I** for bold and italic. Changes save as you type.

## Reviewing

Select text and press **C** to comment or **E** to suggest an edit. Notes sit in the right margin next to what they point at, and suggested edits show inline. Click a note to edit it.

**Copy changes…** (⇧⌘C) copies the review as the original document with [CriticMarkup](https://github.com/CriticMarkup/CriticMarkup-toolkit) marks inline, headed by a one-line prompt:

```
Revise using my comments. Keep my voice and leave unmarked text alone.

{==Most of what we read on a screen arrives wrapped in interface:==}{>>Too abstract. Name two concrete examples<<}
## {~~On quiet~>On restraint~~}
```

Reviews are stored locally, per file. Reviewing never modifies the document.

![Reviewing a document](docs/readme/review.png)

## Shortcuts

| Action | Shortcut |
|---|---|
| Edit / view | ⌘E |
| Comment / suggest edit on selection | C / E |
| Save note / new line | Return / ⇧Return |
| Copy changes | ⇧⌘C |
| Find | ⌘F |
| Zoom | ⌘+ / ⌘− / ⌘0 |

## Build

Needs macOS 14+, Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
make run                      # build and open docs/samples/field-notes.md without installing
make run FILE=path/to/doc.md  # or any file
make test                     # unit, snapshot and review-flow tests; snapshots land in /tmp/folio-snapshots
make install                  # copy to ~/Applications and register it for .md files
make release VERSION=1.3      # signed, notarized Folio.dmg + Sparkle zip on GitHub Releases (see AGENTS.md; needs uv)
make dmg                      # preview the installer DMG from the last build (art: macos/dmg/background.html)
make site                     # deploy the landing page in website/ to Cloudflare
```

Set `DEVELOPMENT_TEAM=<team ID>` to sign with your Apple Development identity.

Design and behaviour are specified in [docs/prd.md](docs/prd.md).
