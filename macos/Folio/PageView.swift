import AppKit
import SwiftUI

/// The page: a TextKit 1 text view, read-only unless editing (PRD §16), centred in a scroll view. SwiftUI draws everything around it.
struct PageView: NSViewRepresentable {
    let model: ReaderModel

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        let layout = PageLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)

        let text = PageTextView(frame: .zero, textContainer: container)
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = true
        text.drawsBackground = true
        text.usesFindBar = true
        text.allowsUndo = false // edits undo through the model (PRD §16)
        text.smartInsertDeleteEnabled = false
        // Typed characters go to the source as typed.
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.insertionPointColor = .clear // the page draws its own caret
        text.isIncrementalSearchingEnabled = true
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.minSize = .zero
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.model = model

        let scroll = NSScrollView()
        scroll.documentView = text
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsetsZero
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak model] _ in
            MainActor.assumeIsolated { model?.scrolled() }
        }
        model.textView = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {}
}

final class PageTextView: NSTextView {
    weak var model: ReaderModel?
    var columnWidth: CGFloat = Renderer.column { didSet { placeColumn() } }
    /// With a review open the column moves left to make room for the margin cards (PRD §11.4).
    var reviewing = false { didSet { if reviewing != oldValue { placeColumn() } } }
    private(set) var columnX: CGFloat = 0
    var columnFrameWidth: CGFloat { textContainer!.size.width }
    static let gap: CGFloat = 48
    static let margin = gap + MarginStack.width + 18 // gap, card, right edge (lines up with the header controls)

    override var textContainerOrigin: NSPoint { NSPoint(x: columnX, y: ReaderModel.topInset) }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        if widthChanged {
            placeColumn()
            DispatchQueue.main.async { [weak self] in
                self?.model?.layoutChanged()
                if self?.inLiveResize == false { self?.model?.rerender() }
            }
        }
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        model?.rerender()
    }

    /// Centred at the reading width; when reviewing, as far right as the cards allow, narrower only if it must be.
    static func place(in w: CGFloat, column: CGFloat, reviewing: Bool) -> (x: CGFloat, width: CGFloat) {
        var width = min(column, max(320, w - 96))
        var x = max(48, (w - width) / 2)
        if reviewing {
            x = max(120, min(x, w - width - margin))
            width = max(360, min(width, w - x - margin))
        }
        return (x, width)
    }

    private func placeColumn() {
        let (x, width) = Self.place(in: frame.width, column: columnWidth, reviewing: reviewing)
        columnX = x
        textContainerInset = NSSize(width: 0, height: ReaderModel.topInset)
        if textContainer?.size.width != width {
            textContainer?.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        }
        needsDisplay = true
        DispatchQueue.main.async { [weak self] in self?.updateCaret() }
    }

    // Code block Copy links underline on hover.
    var hoverRange: NSRange? // cleared when the text is replaced

    // Re-checked on every update: NSTextView rebuilds its own tracking areas and must not drop this one.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if !trackingAreas.contains(where: { $0.owner === self && $0.userInfo?["folio"] != nil }) {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                           owner: self, userInfo: ["folio": true]))
        }
    }

    /// True when a SwiftUI control (header, rail, cards) is over the page at this point: leave the cursor to it.
    private func covered(_ event: NSEvent) -> Bool {
        guard let content = window?.contentView, let frame = content.superview else { return false }
        let hit = content.hitTest(frame.convert(event.locationInWindow, from: nil))
        return hit.map { $0 !== self && !$0.isDescendant(of: self) } ?? false
    }

    override func cursorUpdate(with event: NSEvent) {
        if !covered(event) { super.cursorUpdate(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        if covered(event) { return underline(nil) }
        super.mouseMoved(with: event)
        let i = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        var r = NSRange()
        let inText = i < (textStorage?.length ?? 0)
        let hit = inText && textStorage?.attribute(.folioCopy, at: i, effectiveRange: &r) != nil
        underline(hit ? r : nil)
        // A control that vanished under the mouse can leave its pointer behind; the page owns the cursor here.
        let link = inText && (textStorage?.attribute(.link, at: i, effectiveRange: nil) != nil || textStorage?.attribute(.cursor, at: i, effectiveRange: nil) != nil)
            || checkbox(at: convert(event.locationInWindow, from: nil)) != nil
        (link ? NSCursor.pointingHand : .iBeam).set()
    }

    /// The source offset of the `[` of the to-do checkbox under view point `p`, while editing (when it's clickable).
    private func checkbox(at p: NSPoint) -> Int? {
        guard model?.editing == true, let lm = layoutManager, let tc = textContainer, (textStorage?.length ?? 0) > 0 else { return nil }
        let q = NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
        let g = lm.glyphIndex(for: q, in: tc)
        guard lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc).contains(q) else { return nil }
        return textStorage?.attribute(.folioTask, at: lm.characterIndexForGlyph(at: g), effectiveRange: nil) as? Int
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        underline(nil)
    }

    private func underline(_ r: NSRange?) {
        guard r != hoverRange, let lm = layoutManager, let length = textStorage?.length else { return }
        if let old = hoverRange { lm.removeTemporaryAttribute(.underlineStyle, forCharacterRange: NSIntersectionRange(old, NSRange(location: 0, length: length))) }
        if let r { lm.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, forCharacterRange: r) }
        hoverRange = r
    }

    /// Copy leaves out code line numbers and code block headers, so code pastes clean.
    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        let storage = textStorage!
        let out = NSMutableAttributedString()
        for r in selectedRanges.map(\.rangeValue) {
            storage.enumerateAttribute(.folioNoCopy, in: r) { skip, part, _ in
                if skip == nil { out.append(storage.attributedSubstring(from: part)) }
            }
        }
        pboard.clearContents()
        return pboard.writeObjects([out])
    }

    /// C and E act on a selection (PRD §12), when not editing.
    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        if plain, model?.editing == false, selectedRange().length > 0, let key = event.charactersIgnoringModifiers?.lowercased(), key == "c" || key == "e" {
            model?.startComposer(key == "c" ? .comment : .edit)
            return
        }
        super.keyDown(with: event)
    }

    // MARK: Editing: every change goes to the model, which edits the source and re-renders (PRD §16).

    override func shouldChangeText(in range: NSRange, replacementString: String?) -> Bool {
        if let model, model.editing, let replacementString { model.edit(range, replacementString) }
        return false
    }

    /// A change over several ranges (column selection) has no single place in the source.
    override func shouldChangeText(inRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
        guard affectedRanges.count == 1 else { NSSound.beep(); return false }
        return shouldChangeText(in: affectedRanges[0].rangeValue, replacementString: replacementStrings?.first)
    }

    /// Input methods' provisional text would bypass the source; only committed text is typed.
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if model?.editing != true { super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange) }
    }

    override func insertNewline(_ sender: Any?) { model?.newline() }
    override func insertLineBreak(_ sender: Any?) { model?.newline() }
    override func insertNewlineIgnoringFieldEditor(_ sender: Any?) { model?.newline() }
    override func insertTab(_ sender: Any?) { model?.indent(out: false) }
    override func insertBacktab(_ sender: Any?) { model?.indent(out: true) }
    override func deleteBackward(_ sender: Any?) { model?.delete(forward: false) }
    override func deleteForward(_ sender: Any?) { model?.delete(forward: true) }

    // The caret: drawn here, sized to the text, since AppKit's spans the whole line with its spacing and moves its
    // own caret view back whenever it updates. AppKit's is hidden (insertionPointColor is clear).
    private let caret: NSView = {
        let v = NSView()
        v.wantsLayer = true
        v.isHidden = true
        return v
    }()
    var caretColor: NSColor = .textColor { didSet { caret.layer?.backgroundColor = caretColor.cgColor } }

    func updateCaret() {
        if caret.superview == nil { addSubview(caret) }
        let r = selectedRange()
        guard model?.editing == true, r.length == 0, window?.firstResponder === self, let rect = caretRect(at: r.location) else {
            caret.isHidden = true
            return
        }
        caret.frame = rect
        caret.isHidden = false
    }

    /// From the font's ascender to its descender, on the line's baseline (the glyph location includes the renderer's
    /// baseline offset), at the insertion point's x.
    private func caretRect(at i: Int) -> NSRect? {
        guard let lm = layoutManager, let storage = textStorage, let window, storage.length > 0 else { return nil }
        // At the end of a line, the paragraph's newline has only a font, not the raised baseline of its text: measure
        // the character before it instead.
        let ns = storage.string as NSString
        var c = i < storage.length ? i : storage.length - 1
        if c > 0, ns.character(at: c) == 0x0A, ns.character(at: c - 1) != 0x0A { c -= 1 }
        guard let font = storage.attribute(.font, at: c, effectiveRange: nil) as? NSFont
                ?? (c > 0 ? storage.attribute(.font, at: c - 1, effectiveRange: nil) as? NSFont : nil) else { return nil }
        let g = lm.glyphIndexForCharacter(at: c)
        var baseline = textContainerOrigin.y + lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY + lm.location(forGlyphAt: g).y
        // A newline's location leaves out the baseline offset its text is drawn with (an empty paragraph's only character).
        if ns.character(at: c) == 0x0A { baseline -= storage.attribute(.baselineOffset, at: c, effectiveRange: nil) as? CGFloat ?? 0 }
        if i >= storage.length, storage.string.hasSuffix("\n") { // after a final newline: the extra line below
            baseline = textContainerOrigin.y + lm.extraLineFragmentRect.minY + font.ascender
        }
        let screen = firstRect(forCharacterRange: NSRange(location: i, length: 0), actualRange: nil)
        let x = convert(window.convertFromScreen(screen).origin, from: nil).x
        return NSRect(x: x.rounded() - 1, y: (baseline - font.ascender).rounded(), width: 2, height: (font.ascender - font.descender).rounded())
    }

    override func becomeFirstResponder() -> Bool { defer { DispatchQueue.main.async { self.updateCaret() } }; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool { defer { DispatchQueue.main.async { self.updateCaret() } }; return super.resignFirstResponder() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if let model, model.editing, window?.firstResponder === self, mods == .command || mods == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
            mods.contains(.shift) ? model.editUndo.redo() : model.editUndo.undo()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        updateCaret()
        if !stillSelecting { model?.selectionChanged() }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let i = characterIndexForInsertion(at: p)
        if i < textStorage?.length ?? 0, let block = textStorage?.attribute(.folioCopy, at: i, effectiveRange: nil) as? Int {
            model?.copyCode(block)
            return
        }
        if i < textStorage?.length ?? 0, let index = textStorage?.attribute(.folioDetails, at: i, effectiveRange: nil) as? Int {
            model?.toggleDetails(index)
            return
        }
        // A to-do's checkbox toggles while editing.
        if let bracket = checkbox(at: p) {
            model?.toggleCheckbox(at: bracket)
            return
        }
        let mark = i < textStorage?.length ?? 0 ? textStorage?.attribute(.folioMark, at: i, effectiveRange: nil) as? String : nil
        super.mouseDown(with: event) // tracks the drag until mouse up
        // A plain click (no selection) on a highlight or inline edit opens it.
        if let mark, let id = UUID(uuidString: mark), selectedRange().length == 0, model?.editing == false { model?.open(id) }
    }

}

/// Rounds the corners of background fills (inline code, highlights) and fits them to the text height.
final class PageLayoutManager: NSLayoutManager {
    override func fillBackgroundRectArray(_ rectArray: UnsafePointer<NSRect>, count rectCount: Int, forCharacterRange charRange: NSRange, color: NSColor) {
        guard let tc = textContainers.first, let storage = textStorage, storage.length > 0 else { return }
        // Table borders come through here too: only text fills (code, highlights, selection) get reshaped.
        let i = min(charRange.location, storage.length - 1)
        // Decided by the colour being filled, since a border's range can start on highlighted or selected text.
        let stored = storage.attribute(.backgroundColor, at: i, effectiveRange: nil) as? NSColor == color
        let textFill = stored
            || temporaryAttribute(.backgroundColor, atCharacterIndex: i, effectiveRange: nil) as? NSColor == color
            || color == NSColor.selectedTextBackgroundColor || color == NSColor.unemphasizedSelectedTextBackgroundColor
        guard textFill else { return super.fillBackgroundRectArray(rectArray, count: rectCount, forCharacterRange: charRange, color: color) }
        color.setFill()
        // AppKit's rects span whole line fragments, paragraph spacing included, and the spacing comes as separate
        // slivers. Each rect is moved onto its line's text instead, and the pieces of one line are merged.
        let origin = tc.textView?.textContainerOrigin ?? .zero
        var bands: [CGFloat: NSRect] = [:]
        for i in 0..<rectCount {
            let rect = rectArray[i].offsetBy(dx: -origin.x, dy: -origin.y) // container coordinates
            // One rect can span several lines; give each line it covers its own band.
            enumerateLineFragments(forGlyphRange: glyphRange(forBoundingRect: rect, in: tc)) { fragment, _, _, line, _ in
                guard fragment.intersection(rect).height > fragment.height * 0.4 else { return } // not just its spacing
                // Place the band by the filled run's largest text, not a list marker, checkbox or footnote number.
                var filled = NSIntersectionRange(self.characterRange(forGlyphRange: line, actualGlyphRange: nil), charRange)
                guard filled.length > 0 else { return }
                // Code line numbers and headers aren't copied, so the selection band skips them.
                var startX = rect.minX, chrome = NSRange()
                if storage.attribute(.folioNoCopy, at: filled.location, longestEffectiveRange: &chrome, in: filled) != nil {
                    guard chrome.upperBound < filled.upperBound else { return } // the whole line is chrome
                    filled = NSRange(location: chrome.upperBound, length: filled.upperBound - chrome.upperBound)
                    startX = max(startX, fragment.minX + self.location(forGlyphAt: self.glyphIndexForCharacter(at: filled.location)).x)
                }
                var c = filled.location, font = NSFont.systemFont(ofSize: 1)
                storage.enumerateAttribute(.font, in: filled) { value, r, _ in
                    if let f = value as? NSFont, f.pointSize > font.pointSize { font = f; c = r.location }
                }
                let g = self.glyphIndexForCharacter(at: c)
                // The glyph location already includes any baseline offset.
                let baseline = origin.y + fragment.minY + self.location(forGlyphAt: g).y
                // Equal space above the capitals and below the descenders; inline code also gets room at the sides
                // (it sits between thin spaces widened for this).
                let pad = font.pointSize * 0.22
                let side = stored && font.isFixedPitch ? Renderer.codeSide(font.pointSize) : 0 // inline code, not a selection
                let band = NSRect(x: startX + origin.x - side, y: baseline - font.capHeight - pad,
                                  width: rect.maxX - startX + 2 * side, height: font.capHeight - font.descender + 2 * pad)
                bands[fragment.minY] = bands[fragment.minY].map { $0.union(band) } ?? band
            }
        }
        for r in bands.values { NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill() }
    }
}

/// Gives the window a 52 pt transparent title bar (an empty unified toolbar), so the traffic lights sit
/// centred in the header row and the page scrolls under it (PRD §5).
struct WindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ChromeView() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class ChromeView: NSView {
        override func viewDidMoveToWindow() {
            guard let w = window, w.toolbar == nil else { return }
            let toolbar = NSToolbar(identifier: "folio")
            toolbar.showsBaselineSeparator = false
            w.toolbar = toolbar
            w.toolbarStyle = .unified
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.titlebarSeparatorStyle = .none
            w.styleMask.insert(.fullSizeContentView)
        }
    }
}
