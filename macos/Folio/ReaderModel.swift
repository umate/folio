import AppKit
import SwiftUI

/// The comment or edit being written in the right margin.
struct Composer {
    var kind: Mark.Kind
    var id: UUID?          // set when editing an existing mark
    var quote: String
    var offset: Int
    var text: String
    var y: CGFloat         // top of the passage, in page coordinates
}

/// One window's state: the rendered page, the rail and scroll position.
@MainActor
final class ReaderModel: ObservableObject {
    static let topInset: CGFloat = 92
    /// The reading line, just below the header fade: jumps put their target here, and the rail's current section is the one at it.
    static let anchorLine: CGFloat = 100

    @Published private(set) var rail: [RailItem] = []
    @Published private(set) var current = 0
    @Published private(set) var progress: Double = 0
    @Published private(set) var scrolling = false
    @Published private(set) var flash: String? // briefly replaces the file name: "Code copied"
    @Published private(set) var scrollTop: CGFloat = 0

    // Review (PRD §11)
    @Published private(set) var marks: [Mark] = []
    @Published var composer: Composer?
    @Published private(set) var selectionBox: CGRect?      // the selection, in page coordinates, for the toolbar
    @Published private(set) var markY: [UUID: CGFloat] = [:] // top of each anchored mark, in page coordinates
    @Published private(set) var unanchored: [Mark] = []
    @Published private(set) var markedSections: Set<Int> = []
    @Published private(set) var marginX: CGFloat = 0
    @Published private(set) var columnX: CGFloat = 0
    @Published var hovered: UUID? { didSet { emphasise() } }
    private var flashTask: Task<Void, Never>?
    private var markRanges: [UUID: NSRange] = [:]
    private var numbers: [UUID: Int] = [:]  // comment badges, in document order
    private var composeRange: NSRange?

    weak var textView: PageTextView?
    let url: URL?
    private(set) var source: String
    private var result: RenderResult?
    private var railY: [CGFloat] = []
    private var renderKey = ""
    private var renderBase = ""  // the part of the key that moves the text: source and style
    private var idle: Task<Void, Never>?
    private var expanded: Set<Int> = []
    private var lastStyle: (Palette, Bool, ThemeName, Double, CGFloat)?

    // Editing (PRD §16)
    @Published private(set) var editing = false
    /// The text last read from or written to the file, so the reload of our own save is ignored.
    private(set) var onDisk: String
    private var caretAfterRender: (caret: Int, length: Int)?
    /// Empty paragraphs made with Return: blank lines in the source, shown until typed into or removed.
    private var empties: Set<Int> = []
    private var writeTask: Task<Void, Never>?
    private var typingEnd: Int?  // where the last typed text ended, so a run of typing undoes in one step
    /// Edits undo here, not in the document's undo manager: Folio opens files as a viewer, which can't save through it.
    let editUndo: UndoManager = {
        let u = UndoManager()
        u.groupsByEvent = false // one step per edit, grouped in registerUndo
        return u
    }()

    init(text: String, url: URL?) {
        source = text
        onDisk = text
        self.url = url
        if let url { marks = ReviewStore.load(url) }
    }

    var fileName: String { url?.lastPathComponent ?? "Untitled" }

    /// Re-renders when the text, theme, zoom or width changed, keeping the same passage on screen.
    func apply(palette: Palette, dark: Bool, theme: ThemeName, zoom: Double, width: CGFloat) {
        lastStyle = (palette, dark, theme, zoom, width)
        let z = CGFloat(zoom)
        // Render for the column the window actually has room for, so images and code tab stops fit it.
        let column = fittedColumn(width * z) / z
        let base = "\(source.hashValue)|\(theme)|\(dark)|\(zoom)|\(column)"
        let key = base + "|\(expanded.sorted())|\(marks.map { "\($0.id)\($0.note)" })"
        guard key != renderKey, let tv = textView else { return }
        // Only details or marks changed: keep the exact scroll position. Otherwise keep the same passage.
        let keepY = base == renderBase || caretAfterRender != nil ? tv.enclosingScrollView?.contentView.bounds.minY : nil
        let anchor = topSourceLine()
        renderKey = key
        renderBase = base

        let renderer = Renderer(palette: palette, zoom: z, baseURL: url, expanded: expanded, column: column)
        var r = renderer.render(source, modified: modificationDate)
        let text = NSMutableAttributedString(attributedString: r.text)
        // Spaces just typed at the end of a line, which rendering drops, show so the caret can sit after them.
        if let caret = caretAfterRender?.caret, Editor.renderedCaret(caret, in: text) == nil,
           let start = Editor.droppedSpaces(before: caret, in: text, source: source as NSString),
           let at = Editor.renderedCaret(start, in: text), at > 0 {
            var a = text.attributes(at: at - 1, effectiveRange: nil)
            a[.folioSrc] = start
            a[.folioMark] = nil
            a[.link] = nil
            text.insert(NSAttributedString(string: (source as NSString).substring(with: NSRange(location: start, length: caret - start)), attributes: a), at: at)
            for i in r.rail.indices where r.rail[i].location >= at { r.rail[i].location += caret - start }
        }
        // Empty paragraphs, and a caret on a line with no text yet, get an empty paragraph to sit in.
        if let caret = caretAfterRender?.caret { empties.insert(caret) }
        empties = empties.filter { Editor.renderedCaret($0, in: text) == nil }
        for slot in empties.sorted(by: >) {
            let at = Editor.placeholderLocation(slot, in: text) ?? text.length
            var empty = NSMutableAttributedString(attributedString: renderer.emptyParagraph(src: slot))
            if at == text.length {
                var a = text.attributes(at: text.length - 1, effectiveRange: nil)
                a[.folioSrc] = nil
                a[.folioInsert] = nil
                empty = NSMutableAttributedString(string: "\n", attributes: a)
                empty.append(renderer.emptyParagraph(src: slot))
            }
            text.insert(empty, at: at)
            for i in r.rail.indices where r.rail[i].location >= at { r.rail[i].location += empty.length }
        }
        decorate(text, rail: &r.rail, palette: palette, zoom: z)
        result = r
        tv.columnWidth = width * z
        tv.reviewing = !marks.isEmpty || composer != nil
        tv.backgroundColor = palette.page
        tv.caretColor = palette.ink
        tv.isEditable = editing
        tv.selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
        tv.linkTextAttributes = [.foregroundColor: palette.accent, .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
        tv.setFrameSize(tv.frame.size) // re-centre for the new column width
        tv.textStorage?.setAttributedString(text)
        tv.hoverRange = nil
        // A comment being written keeps its passage highlighted in the new text.
        composeRange = composer.flatMap { c in
            c.id == nil ? Review.renderedRange(of: NSRange(location: c.offset, length: (c.quote as NSString).length), in: text) : nil
        }
        if let r = composeRange { tv.layoutManager?.addTemporaryAttribute(.backgroundColor, value: palette.hilite, forCharacterRange: r) }
        let reveal = caretAfterRender != nil
        if let (caret, length) = caretAfterRender, let a = Editor.renderedCaret(caret, in: text) {
            let b = length > 0 ? Editor.renderedCaret(caret + length, in: text) ?? a : a
            tv.setSelectedRange(NSRange(location: a, length: max(0, b - a)))
        }
        caretAfterRender = nil
        layoutChanged()
        tv.updateCaret()
        // After AppKit's own scroll-to-selection that follows replacing the text.
        DispatchQueue.main.async { [self] in
            if let keepY { scroll(toY: keepY, animated: false) } else if let anchor { scroll(toSourceLine: anchor, animated: false) } else { scroll(toY: 0, animated: false) }
            if reveal { tv.scrollRangeToVisible(tv.selectedRange()) }
        }
    }

    private func fittedColumn(_ preferred: CGFloat) -> CGFloat {
        guard let tv = textView, tv.frame.width > 0 else { return preferred }
        return PageTextView.place(in: tv.frame.width, column: preferred, reviewing: !marks.isEmpty || composer != nil).width
    }

    /// Also called after a resize: a no-op unless the column the window has room for changed.
    func rerender() {
        if let (p, d, t, z, w) = lastStyle { apply(palette: p, dark: d, theme: t, zoom: z, width: w) }
    }

    /// The file changed on disk.
    func setSource(_ text: String) {
        source = text
        onDisk = text
        empties = []
        typingEnd = nil
        writeTask?.cancel()
        editUndo.removeAllActions() // its states are of the old text
    }

    private var modificationDate: Date? {
        url.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
    }

    // MARK: Layout and scrolling

    func layoutChanged() {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        lm.ensureLayout(for: tc)
        if let r = result {
            rail = r.rail
            railY = r.rail.map { y(ofCharacter: $0.location) }
        }
        markY = markRanges.mapValues { y(ofCharacter: $0.location) }
        if let r = composeRange { composer?.y = y(ofCharacter: r.location) } else if let id = composer?.id, let y = markY[id] { composer?.y = y }
        columnX = tv.columnX
        marginX = tv.columnX + tv.columnFrameWidth + PageTextView.gap
        selectionChanged()
        scrolled()
    }

    private func y(ofCharacter i: Int) -> CGFloat {
        guard let tv = textView, let lm = tv.layoutManager, let length = tv.textStorage?.length, length > 0 else { return 0 }
        let glyph = lm.glyphIndexForCharacter(at: min(i, length - 1))
        return lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + tv.textContainerOrigin.y
    }

    func scrolled() {
        guard let tv = textView, let clip = tv.enclosingScrollView?.contentView else { return }
        let top = clip.bounds.minY
        let height = clip.bounds.height
        let maxScroll = max(1, tv.frame.height - height)
        scrollTop = top
        progress = min(1, max(0, top / maxScroll))
        // The current section is the last one starting at or above the reading line.
        let line = top + Self.anchorLine + 1
        current = max(0, (railY.lastIndex(where: { $0 <= line }) ?? 0))
        if top >= maxScroll - 1, !railY.isEmpty { current = railY.count - 1 }

        scrolling = true
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self?.scrolling = false }
        }
    }

    func scroll(toRail index: Int) {
        guard railY.indices.contains(index) else { return }
        scroll(toY: railY[index] - Self.anchorLine, animated: true)
        flash(location: rail[index].location)
    }

    private func scroll(toY y: CGFloat, animated: Bool) {
        guard let tv = textView, let scroll = tv.enclosingScrollView else { return }
        let maxY = max(0, tv.frame.height - scroll.contentView.bounds.height)
        let target = NSPoint(x: 0, y: min(max(0, y), maxY))
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                scroll.contentView.animator().setBoundsOrigin(target)
            } completionHandler: {
                MainActor.assumeIsolated { scroll.reflectScrolledClipView(scroll.contentView) }
            }
        } else {
            scroll.contentView.setBoundsOrigin(target)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    /// The heading flashes once so the reader lands on it.
    private func flash(location: Int) {
        guard let tv = textView, let storage = tv.textStorage, location < storage.length else { return }
        let range = (storage.string as NSString).paragraphRange(for: NSRange(location: location, length: 0))
        let color = (storage.attribute(.foregroundColor, at: location, effectiveRange: nil) as? NSColor) ?? .textColor
        tv.layoutManager?.addTemporaryAttribute(.backgroundColor, value: color.withAlphaComponent(0.08), forCharacterRange: range)
        Task { [weak tv] in
            try? await Task.sleep(for: .milliseconds(600))
            tv?.layoutManager?.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
        }
    }

    // MARK: Keeping the passage on screen across re-renders

    /// The source line of the passage at the top of the window.
    private func topSourceLine() -> Int? {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer, (tv.textStorage?.length ?? 0) > 0,
              let clip = tv.enclosingScrollView?.contentView, clip.bounds.minY > 1 else { return nil }
        let point = NSPoint(x: 0, y: clip.bounds.minY + Self.anchorLine - tv.textContainerOrigin.y)
        let glyph = lm.glyphIndex(for: point, in: tc)
        let char = lm.characterIndexForGlyph(at: glyph)
        return result?.rail.last(where: { $0.location <= char })?.sourceLine
    }

    private func scroll(toSourceLine line: Int, animated: Bool) {
        guard let item = result?.rail.last(where: { $0.sourceLine <= line }) else { return }
        scroll(toY: y(ofCharacter: item.location) - Self.anchorLine, animated: animated)
    }

    // MARK: Actions

    func toggleDetails(_ index: Int) {
        if expanded.remove(index) == nil { expanded.insert(index) }
        rerender()
    }

    func copyCode(_ index: Int) {
        guard let r = result, r.codeBlocks.indices.contains(index) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(r.codeBlocks[index], forType: .string)
        show("Code copied")
    }

    private func show(_ message: String) {
        flash = message
        flashTask?.cancel()
        flashTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self?.flash = nil }
        }
    }

    // MARK: Review

    private func save(_ new: [Mark]) {
        marks = new
        if let url { ReviewStore.save(new, for: url) }
        rerender()
    }

    var summary: String {
        let c = marks.count { $0.kind == .comment }, e = marks.count - c
        return [c > 0 ? "\(c) comment\(c == 1 ? "" : "s")" : nil, e > 0 ? "\(e) edit\(e == 1 ? "" : "s")" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// The badge number of a comment, or the number a new one at `offset` would get.
    func number(of id: UUID?, offset: Int) -> Int {
        if let id, let n = numbers[id] { return n }
        return marks.count { $0.kind == .comment && numbers[$0.id] != nil && $0.offset < offset } + 1
    }

    /// Highlights, badges and inline edits (struck old text plus the new text) on freshly rendered text.
    private func decorate(_ text: NSMutableAttributedString, rail: inout [RailItem], palette pal: Palette, zoom z: CGFloat) {
        let ns = source as NSString
        let all = NSRange(location: 0, length: text.length)
        var placed: [(mark: Mark, src: NSRange, r: NSRange)] = []
        var lost: [Mark] = []
        for m in marks {
            guard let src = Review.anchor(m, in: ns), let r = Review.renderedRange(of: src, in: text) else { lost.append(m); continue }
            placed.append((m, src, r))
        }
        unanchored = lost
        markedSections = Set(placed.map { p in
            let line = ns.substring(to: p.src.location).count { $0 == "\n" } + 1
            return rail.lastIndex { $0.isHeading && $0.sourceLine <= line } ?? 0
        })
        let comments = placed.filter { $0.mark.kind == .comment }.sorted { $0.src.location < $1.src.location }
        numbers = Dictionary(uniqueKeysWithValues: comments.enumerated().map { ($1.mark.id, $0 + 1) })
        // Latest end first, so ranges not yet handled stay valid as text is inserted.
        for (m, _, r) in placed.sorted(by: { $0.r.upperBound > $1.r.upperBound }) {
            let tag = m.id.uuidString
            text.addAttribute(.folioMark, value: tag, range: r)
            var insert = NSMutableAttributedString()
            if m.kind == .comment {
                text.addAttribute(.backgroundColor, value: pal.hilite, range: r)
                insert = badge(numbers[m.id]!, palette: pal, zoom: z, base: text.attributes(at: r.upperBound - 1, effectiveRange: nil))
            } else {
                text.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: pal.mute, .strikethroughColor: pal.mute], range: r)
                var a = text.attributes(at: r.upperBound - 1, effectiveRange: nil)
                a[.folioSrc] = nil
                a[.backgroundColor] = nil
                insert.append(NSAttributedString(string: " ", attributes: a))
                a[.foregroundColor] = pal.accent
                a[.underlineStyle] = NSUnderlineStyle.single.rawValue
                insert.append(NSAttributedString(string: m.note, attributes: a))
            }
            insert.addAttribute(.folioMark, value: tag, range: NSRange(location: 0, length: insert.length))
            // The rest of the source run gets its own offset, or the insertion would shift its mapping.
            var run = NSRange()
            if let off = Renderer.sourceOffset(text, at: r.upperBound),
               text.attribute(.folioSrc, at: r.upperBound, longestEffectiveRange: &run, in: all) != nil {
                text.addAttribute(.folioSrc, value: off, range: NSRange(location: r.upperBound, length: run.upperBound - r.upperBound))
            }
            text.insert(insert, at: r.upperBound)
            for i in rail.indices where rail[i].location >= r.upperBound { rail[i].location += insert.length }
        }
        markRanges = [:]
        text.enumerateAttribute(.folioMark, in: NSRange(location: 0, length: text.length)) { value, r, _ in
            guard let s = value as? String, let id = UUID(uuidString: s) else { return }
            markRanges[id] = markRanges[id].map { NSUnionRange($0, r) } ?? r
        }
    }

    /// The numbered accent badge at the end of a comment's highlight.
    private func badge(_ n: Int, palette pal: Palette, zoom z: CGFloat, base: [NSAttributedString.Key: Any]) -> NSMutableAttributedString {
        let font = Fonts.sans(8 * z, 600)
        let label = "\(n)" as NSString
        let d = 13 * z
        let ts = label.size(withAttributes: [.font: font])
        let accent = pal.accent, page = pal.page
        let image = NSImage(size: NSSize(width: d + 2 * z, height: d), flipped: false) { _ in
            accent.setFill()
            NSBezierPath(ovalIn: NSRect(x: 2 * z, y: 0, width: d, height: d)).fill()
            label.draw(at: NSPoint(x: 2 * z + (d - ts.width) / 2, y: (d - ts.height) / 2), withAttributes: [.font: font, .foregroundColor: page])
            return true
        }
        let a = NSTextAttachment()
        a.image = image
        let size = (base[.font] as? NSFont)?.pointSize ?? 17 * z
        a.bounds = NSRect(x: 0, y: size * 0.45, width: d + 2 * z, height: d)
        let s = NSMutableAttributedString(attachment: a)
        if let b = base[.baselineOffset] { s.addAttribute(.baselineOffset, value: b, range: NSRange(location: 0, length: s.length)) }
        if let p = base[.paragraphStyle] { s.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: s.length)) }
        return s
    }

    /// Called when the selection settles: shows or hides the Comment / Suggest edit toolbar.
    func selectionChanged() {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        let r = tv.selectedRange()
        guard r.length > 0, composer == nil, !editing, selectedSource() != nil else { selectionBox = nil; return }
        let rect = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: tc)
        selectionBox = rect.offsetBy(dx: tv.textContainerOrigin.x, dy: tv.textContainerOrigin.y)
    }

    /// The source text under the selection, unless it overlaps a mark already there.
    private func selectedSource() -> NSRange? {
        guard let tv = textView, let storage = tv.textStorage else { return nil }
        let r = tv.selectedRange()
        guard r.length > 0, let src = Review.sourceRange(ofRendered: r, in: storage), src.length > 0 else { return nil }
        let ns = source as NSString
        guard src.upperBound <= ns.length,
              !marks.contains(where: { Review.anchor($0, in: ns).map { NSIntersectionRange($0, src).length > 0 } ?? false }) else { return nil }
        return src
    }

    func startComposer(_ kind: Mark.Kind) {
        guard let tv = textView, let src = selectedSource() else { return }
        clearComposeHighlight()
        let quote = (source as NSString).substring(with: src)
        let r = tv.selectedRange()
        composer = Composer(kind: kind, id: nil, quote: quote, offset: src.location, text: kind == .edit ? quote : "", y: y(ofCharacter: r.location))
        composeRange = r
        tv.layoutManager?.addTemporaryAttribute(.backgroundColor, value: lastStyle!.0.hilite, forCharacterRange: r)
        tv.setSelectedRange(NSRange(location: r.location, length: 0))
        selectionBox = nil
        tv.reviewing = true
        layoutChanged()
    }

    private func clearComposeHighlight() {
        if let r = composeRange { textView?.layoutManager?.removeTemporaryAttribute(.backgroundColor, forCharacterRange: r) }
        composeRange = nil
    }

    /// Opens a saved mark for editing (click on its highlight, inline edit or card).
    func open(_ id: UUID) {
        guard let m = marks.first(where: { $0.id == id }) else { return }
        clearComposeHighlight()
        composer = Composer(kind: m.kind, id: m.id, quote: m.quote, offset: m.offset, text: m.note, y: markY[id] ?? ReaderModel.topInset)
        selectionBox = nil
    }

    func cancelComposer() {
        clearComposeHighlight()
        composer = nil
        textView?.reviewing = !marks.isEmpty
        layoutChanged()
        textView?.window?.makeFirstResponder(textView)
    }

    func saveComposer() {
        guard let c = composer else { return }
        let note = c.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if c.kind == .comment, note.isEmpty { return }
        var new = marks
        if let id = c.id, let i = new.firstIndex(where: { $0.id == id }) {
            new[i].note = note
        } else {
            new.append(Mark(kind: c.kind, quote: c.quote, offset: c.offset, note: note))
        }
        clearComposeHighlight()
        composer = nil
        save(new)
        textView?.window?.makeFirstResponder(textView)
    }

    func delete(_ id: UUID) {
        if composer?.id == id { composer = nil }
        save(marks.filter { $0.id != id })
    }

    /// Clear review, undoable from Edit ▸ Undo. Undo keeps marks added since.
    func clearReview(undo: UndoManager?) {
        let old = marks
        undo?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { model.save(old + model.marks.filter { m in !old.contains { $0.id == m.id } }) }
        }
        undo?.setActionName("Clear Review")
        save([])
    }

    func scroll(toMark id: UUID) {
        guard let y = markY[id] else { return }
        scroll(toY: y - Self.anchorLine, animated: true)
    }

    /// Hovering a card darkens its highlight.
    private func emphasise() {
        guard let lm = textView?.layoutManager, let storage = textView?.textStorage else { return }
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
        if let r = composeRange, let style = lastStyle { lm.addTemporaryAttribute(.backgroundColor, value: style.0.hilite, forCharacterRange: r) }
        guard let id = hovered, let r = markRanges[id], let style = lastStyle else { return }
        let strong = style.0.hilite.blended(withFraction: 0.18, of: style.0.accent) ?? style.0.hilite
        lm.addTemporaryAttribute(.backgroundColor, value: strong, forCharacterRange: r)
    }

    func exportText() -> String {
        Review.export(source: source, marks: marks, prompt: Review.prompt)
    }

    /// ⇧⌘C: the whole document with the review, on the clipboard.
    func copyChanges() {
        guard !marks.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(exportText(), forType: .string)
        show("Copied \(summary)")
    }

    // MARK: Editing (PRD §16)

    /// ⌘E: the page becomes editable in place, or back to reading. Leaving saves at once.
    func toggleEditing() {
        if !editing, let url, (try? String(contentsOf: url, encoding: .utf8)) == nil { return show("Only UTF-8 files can be edited") }
        if composer != nil { cancelComposer() }
        editing.toggle()
        selectionBox = nil
        typingEnd = nil
        empties = []
        if !editing { writeFile() }
        renderKey = "" // placeholders and editability change even when the source didn't
        rerender()
        textView?.window?.makeFirstResponder(textView)
    }

    /// Typing, pasting or deleting over rendered range `r`, made to the source.
    func edit(_ r: NSRange, _ typed: String) {
        guard let text = textView?.textStorage else { return }
        let s = typed.replacingOccurrences(of: "\u{FFFC}", with: "") // pasted attachments have no source
        commit(Editor.replace(r, with: s, in: text, source: source as NSString), typed: r.length == 0 && !s.isEmpty && !s.contains("\n") ? s : nil)
    }

    func newline() { atCaret { Editor.newline(at: $0, in: $1) } }
    func indent(out: Bool) { atCaret { Editor.indent(at: $0, out: out, in: $1) } }

    func delete(forward: Bool) {
        guard let tv = textView, let text = tv.textStorage else { return }
        let sel = tv.selectedRange()
        if sel.length > 0 { return edit(sel, "") }
        let at = forward ? sel.location : sel.location - 1
        guard at >= 0, at < text.length else { return }
        let ch = (text.string as NSString).rangeOfComposedCharacterSequence(at: at)
        if Editor.mapped(ch.location, in: text, source: source as NSString) != nil { return edit(ch, "") }
        atCaret { forward ? Editor.joinForward(at: $0, in: $1) : Editor.joinBackward(at: $0, in: $1) }
    }

    /// ⌘T on the lines of the selection.
    func toggleTask() {
        guard editing, let tv = textView, let text = tv.textStorage else { return }
        let ns = source as NSString, sel = tv.selectedRange()
        guard let a = Editor.sourceCaret(sel.location, in: text, source: ns) else { return NSSound.beep() }
        let b = sel.length > 0 ? Editor.segments(sel, in: text, source: ns)?.ranges.last?.upperBound ?? a : a
        commit(Editor.toggleTask(from: a, to: b, in: ns))
    }

    /// ⌘B with "**", ⌘I with "*".
    func wrap(_ marker: String) {
        guard editing, let tv = textView, let text = tv.textStorage else { return }
        let ns = source as NSString
        guard let segs = Editor.segments(tv.selectedRange(), in: text, source: ns)?.ranges else { return NSSound.beep() }
        commit(Editor.wrap(NSRange(location: segs[0].location, length: segs.last!.upperBound - segs[0].location), marker: marker, in: ns))
    }

    func toggleCheckbox(at bracket: Int) {
        commit(Editor.toggleCheckbox(at: bracket, in: source as NSString))
    }

    private func atCaret(_ f: (Int, NSString) -> Change?) {
        guard let off = currentSourceCaret else { return NSSound.beep() }
        commit(f(off, source as NSString))
    }

    private var currentSourceCaret: Int? {
        textView.flatMap { tv in tv.textStorage.flatMap { Editor.sourceCaret(tv.selectedRange().location, in: $0, source: source as NSString) } }
    }

    /// Applies a change: undo, re-render with the caret in place, save shortly after.
    private func commit(_ change: Change?, typed: String? = nil) {
        guard editing, let change, change.source != source else { return NSSound.beep() }
        // A run of typing undoes in one step.
        let from = typed.map { change.caret - ($0 as NSString).length }
        if from == nil || from != typingEnd { registerUndo(source, caret: from ?? currentSourceCaret ?? change.caret) }
        typingEnd = typed == nil ? nil : change.caret
        present(change)
    }

    private func registerUndo(_ old: String, caret: Int) {
        let group = !editUndo.isUndoing && !editUndo.isRedoing
        if group { editUndo.beginUndoGrouping() }
        defer { if group { editUndo.endUndoGrouping() } }
        editUndo.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.registerUndo(model.source, caret: model.currentSourceCaret ?? caret)
                model.typingEnd = nil
                model.present(Change(source: old, caret: min(caret, (old as NSString).length)))
            }
        }
    }

    private func present(_ change: Change) {
        moveEmpties(from: source, to: change.source)
        if let e = change.empty { empties.insert(e) }
        source = change.source
        caretAfterRender = (change.caret, change.length)
        rerender()
        writeTask?.cancel()
        writeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.5))
            if !Task.isCancelled { self?.writeFile() }
        }
    }

    /// Keeps empty paragraphs at their place through an edit: those after it move with the text, one typed into goes.
    private func moveEmpties(from old: String, to new: String) {
        let a = old as NSString, b = new as NSString
        let m = min(a.length, b.length)
        var start = 0, tail = 0
        while start < m, a.character(at: start) == b.character(at: start) { start += 1 }
        while tail < m - start, a.character(at: a.length - 1 - tail) == b.character(at: b.length - 1 - tail) { tail += 1 }
        let removed = a.length - start - tail
        let inserted = b.substring(with: NSRange(location: start, length: b.length - start - tail))
        empties = Set(empties.compactMap { p in
            if p < start { return p }
            if p == start { return removed == 0 && !inserted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : p }
            if p < start + removed { return nil }
            return p + (inserted as NSString).length - removed
        })
    }

    /// Saves the source to the file if it changed. Called shortly after each edit, on leaving edit mode and on close.
    func writeFile() {
        writeTask?.cancel()
        guard let url, source != onDisk else { return }
        let file = url.resolvingSymlinksInPath()
        // Changed by another app since we read it: theirs wins, and the page says so.
        guard let disk = try? String(contentsOf: file, encoding: .utf8), disk == onDisk else {
            if let disk = try? String(contentsOf: file, encoding: .utf8) { setSource(disk); rerender() }
            return show("Changed on disk: reloaded")
        }
        do {
            try source.write(to: file, atomically: true, encoding: .utf8)
            onDisk = source
        } catch {
            show("Couldn’t save: \(error.localizedDescription)")
        }
    }
}
