import AppKit
import Markdown

extension NSAttributedString.Key {
    /// Index into `RenderResult.codeBlocks`; marks a code block's Copy button.
    static let folioCopy = NSAttributedString.Key("folioCopy")
    /// Index of a `<details>` block; marks its summary row, which toggles it.
    static let folioDetails = NSAttributedString.Key("folioDetails")
    /// UTF-16 offset in the source file of the run's first character, so selections map back to source text.
    static let folioSrc = NSAttributedString.Key("folioSrc")
    static let folioMark = NSAttributedString.Key("folioMark") // review mark id on its highlight, badge or inline edit
    /// Chrome that a text copy leaves out: code line numbers and the code block header.
    static let folioNoCopy = NSAttributedString.Key("folioNoCopy")
    /// Source offset a caret just before this character types at, where no source text is shown: an empty list item or code line.
    static let folioInsert = NSAttributedString.Key("folioInsert")
    /// Source offset of a to-do's `[ ]`, on its checkbox.
    static let folioTask = NSAttributedString.Key("folioTask")
}

/// One bar in the progress rail: a heading or a top-level block of body content.
struct RailItem: Equatable {
    var title: String      // the heading's text, or the heading this block sits under
    var isHeading: Bool
    var level: Int         // heading level; 0 for body blocks
    var weight: Int        // characters, used for bar length
    var location: Int      // character offset in the rendered text
    var sourceLine: Int    // 1-based line in the file, to keep the passage on screen across re-renders
}

struct RenderResult {
    let text: NSAttributedString
    var rail: [RailItem]
    let codeBlocks: [String]
}

/// Front matter: hidden from the page; title/date/tags feed the meta line (PRD §9).
struct FrontMatter {
    var date: String?
    var tags: [String] = []
    var body: Substring
    var lineOffset = 0

    init(_ source: String) {
        body = source[...]
        guard source.hasPrefix("---\n") || source.hasPrefix("---\r\n") else { return }
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        guard let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return }
        for line in lines[1..<end] {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            switch parts[0].trimmingCharacters(in: .whitespaces).lowercased() {
            case "date": date = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            case "tags":
                tags = value.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                    .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"'"))) }
                    .filter { !$0.isEmpty }
            default: break
            }
        }
        lineOffset = end + 1
        body = lines[(end + 1)...].joined(separator: "\n")[...]
    }
}

/// Renders Markdown into the attributed string shown by the page's NSTextView (TextKit 1).
final class Renderer {
    enum Family { case serif, sans, mono }

    struct Style {
        var family: Family = .serif
        var size: CGFloat = 17
        var weight: CGFloat = 400
        var italic = false
        var color: NSColor
        var tracking: CGFloat = 0
        var uppercase = false
    }

    /// Where a block sits: list indentation and enclosing quote/card blocks.
    struct Ctx {
        var indent: CGFloat = 0
        var blocks: [NSTextBlock] = []
        var listDepth = 0
        var quote = false
    }

    static let column: CGFloat = 600 // the Normal width
    /// Side padding of an inline code background, for its font size.
    static func codeSide(_ size: CGFloat) -> CGFloat { (size * 0.3).rounded() }
    private let column: CGFloat

    let pal: Palette
    let z: CGFloat
    let baseURL: URL?
    private let out = NSMutableAttributedString()
    private var rail: [RailItem] = []
    private var codeBlocks: [String] = []
    private var lastHeading = ""
    private var lineOffset = 0
    private var baseline: CGFloat = 0
    private let expanded: Set<Int>
    private var detailsCount = 0
    private var hiding = false           // inside a collapsed <details>
    private var notes: [String: String] = [:]
    private var noteOrder: [String] = []
    private var equations = 0
    private var sourceLineStarts: [Int] = []  // UTF-16 offset of each line of the file
    private var bodyLines: [Substring] = []    // the parsed (preprocessed) body, for converting cmark's UTF-8 columns
    private var source: NSString = ""

    init(palette: Palette, zoom: CGFloat, baseURL: URL?, expanded: Set<Int> = [], column: CGFloat = Renderer.column) {
        self.column = column
        self.expanded = expanded
        pal = palette
        z = zoom
        self.baseURL = baseURL
    }

    func render(_ source: String, modified: Date?) -> RenderResult {
        self.source = source as NSString
        let fm = FrontMatter(source)
        lineOffset = fm.lineOffset
        let (body, defs) = Self.preprocess(String(fm.body))
        bodyLines = body.split(separator: "\n", omittingEmptySubsequences: false)
        var start = 0
        for line in source.split(separator: "\n", omittingEmptySubsequences: false) {
            sourceLineStarts.append(start)
            start += line.utf16.count + 1
        }
        notes = defs
        let doc = Document(parsing: body)
        let words = fm.body.split(whereSeparator: { $0.isWhitespace }).count

        var blocks = Array(doc.blockChildren)
        // Meta line above the H1: date · reading time · tags
        var meta = [fm.date.map(Self.prettyDate) ?? modified.map { Self.dateFormat.string(from: $0) }, "\(max(1, Int((Double(words) / 230).rounded(.up)))) min read"].compactMap { $0 }
        if !fm.tags.isEmpty { meta.append(fm.tags.map { "#\($0)" }.joined(separator: "  ")) }
        let metaStyle = Style(family: .sans, size: 11, color: pal.mute)
        appendParagraph(style: paragraph(metaStyle, lineHeight: 1.4, after: 14), NSAttributedString(string: meta.joined(separator: "  ·  "), attributes: attrs(metaStyle)), ctx: Ctx())

        // The H1 and a following all-italic paragraph (the lede) get their own treatment.
        if let h = blocks.first as? Heading, h.level == 1 {
            block(h, Ctx())
            blocks.removeFirst()
            if let p = blocks.first as? Paragraph, p.childCount == 1, p.child(at: 0) is Emphasis {
                let s = Style(size: 21, color: pal.ink) // the Emphasis inside makes it italic
                railMark(p, isHeading: false, level: 0) {
                    appendParagraph(style: paragraph(s, lineHeight: 1.45, after: 18), inlines(p, s), ctx: Ctx())
                }
                blocks.removeFirst()
            }
        }
        for b in blocks { block(b, Ctx()) }
        footnotes()
        trimTrailingNewline()
        return RenderResult(text: out, rail: rail, codeBlocks: codeBlocks)
    }

    // MARK: Blocks

    private func block(_ m: Markup, _ ctx: Ctx) {
        let top = ctx.listDepth == 0 && ctx.blocks.isEmpty
        if hiding {
            if (m as? HTMLBlock)?.rawHTML.range(of: "</details>", options: .caseInsensitive) != nil { hiding = false }
            return
        }
        switch m {
        case let h as Heading:
            lastHeading = h.plainText
            railMark(h, isHeading: true, level: h.level) { heading(h, ctx) }
        case let p as Paragraph:
            top ? railMark(p, isHeading: false, level: 0) { paragraphBlock(p, ctx) } : paragraphBlock(p, ctx)
        case let l as UnorderedList:
            top ? railMark(l, isHeading: false, level: 0) { list(l, ordered: false, ctx) } : list(l, ordered: false, ctx)
        case let l as OrderedList:
            top ? railMark(l, isHeading: false, level: 0) { list(l, ordered: true, ctx) } : list(l, ordered: true, ctx)
        case let q as BlockQuote:
            top ? railMark(q, isHeading: false, level: 0) { quote(q, ctx) } : quote(q, ctx)
        case let c as CodeBlock where c.language?.lowercased() == "math":
            top ? railMark(c, isHeading: false, level: 0) { displayMath(c.code, ctx) } : displayMath(c.code, ctx)
        case let c as CodeBlock:
            top ? railMark(c, isHeading: false, level: 0) { code(c, ctx) } : code(c, ctx)
        case let t as Table:
            top ? railMark(t, isHeading: false, level: 0) { table(t, ctx) } : table(t, ctx)
        case is ThematicBreak:
            let s = Style(size: 20, color: pal.mute)
            var ps = paragraph(s, lineHeight: 1.2, before: 14, after: 24, ctx: ctx)
            ps = with(ps) { $0.alignment = .center }
            appendParagraph(style: ps, NSAttributedString(string: "⁂", attributes: attrs(s)), ctx: ctx)
        case let html as HTMLBlock where html.rawHTML.range(of: "<details", options: .caseInsensitive) != nil:
            railMark(html, isHeading: false, level: 0) { details(html, ctx) }
        case let html as HTMLBlock where html.rawHTML.range(of: #"^\s*</(details|summary)>\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil:
            break
        case let html as HTMLBlock:
            let s = Style(family: .mono, size: 13, color: pal.mute)
            appendParagraph(style: paragraph(s, lineHeight: 1.5, after: 12, ctx: ctx), NSAttributedString(string: html.rawHTML.trimmingCharacters(in: .newlines), attributes: attrs(s)), ctx: ctx)
        default:
            for c in m.children { block(c, ctx) }
        }
    }

    /// Records a rail bar for a top-level block rendered by `body`.
    private func railMark(_ m: Markup, isHeading: Bool, level: Int, _ body: () -> Void) {
        let start = out.length
        body()
        let line = (m.range?.lowerBound.line ?? 1) + lineOffset
        rail.append(RailItem(title: lastHeading, isHeading: isHeading, level: level, weight: out.length - start, location: start, sourceLine: line))
    }

    private func heading(_ h: Heading, _ ctx: Ctx) {
        var s = Style(color: pal.ink)
        let ps: NSParagraphStyle
        switch h.level {
        case 1:
            s.size = 48; s.weight = 500; s.tracking = -0.9
            ps = paragraph(s, lineHeight: 1.05, after: 20, ctx: ctx)
        case 2:
            s.size = 28; s.weight = 500
            ps = paragraph(s, lineHeight: 1.2, before: 22, after: 10, ctx: ctx)
        case 3:
            s.size = 21; s.weight = 500
            ps = paragraph(s, lineHeight: 1.3, before: 16, after: 8, ctx: ctx)
        default:
            s.family = .sans; s.size = 12; s.weight = 600; s.tracking = 1; s.uppercase = true
            if h.level > 4 { s.color = pal.mute }
            ps = paragraph(s, lineHeight: 1.4, before: 14, after: 8, ctx: ctx)
        }
        let text = NSMutableAttributedString(attributedString: inlines(h, s))
        if s.uppercase, text.string.uppercased().utf16.count == text.length {
            text.mutableString.setString(text.string.uppercased())
        }
        appendParagraph(style: ps, text, ctx: ctx)
    }

    private var bodyStyle: Style { Style(color: pal.body) }

    private func paragraphBlock(_ p: Paragraph, _ ctx: Ctx) {
        // A paragraph that is only an image becomes a figure.
        if p.childCount == 1, let img = p.child(at: 0) as? Markdown.Image {
            figure(img, ctx)
            return
        }
        // A paragraph that is only $$…$$ is display math.
        if p.childCount == 1, let c = p.child(at: 0) as? InlineCode, c.code.hasPrefix("$$"), c.code.hasSuffix("$$"), c.code.count > 4 {
            displayMath(String(c.code.dropFirst(2).dropLast(2)), ctx)
            return
        }
        var s = bodyStyle
        if ctx.quote { s.italic = true }
        appendParagraph(style: paragraph(s, lineHeight: 1.6, after: ctx.listDepth > 0 ? 2 : 12, ctx: ctx), inlines(p, s), ctx: ctx)
    }

    // MARK: Lists

    private func list(_ l: ListItemContainer, ordered: Bool, _ ctx: Ctx) {
        let depth = ctx.listDepth
        let start = (l as? OrderedList).map { Int($0.startIndex) } ?? 1
        for (i, item) in l.listItems.enumerated() {
            let markerText: String
            var markerStyle = Style(color: depth == 0 ? pal.accent : pal.mute)
            if ordered {
                markerStyle = Style(family: .sans, size: 13, color: depth == 0 ? pal.accent : pal.mute)
                markerText = Self.ordinal(start + i, depth: depth) + "."
            } else {
                markerText = ["—", "◦", "·", "–"][depth % 4]
                if depth == 3 { markerStyle.color = pal.mute }
            }
            let checked = item.checkbox == .checked
            var textStyle = bodyStyle
            if checked { textStyle.color = pal.mute }
            if ctx.quote { textStyle.italic = true }

            let markerIndent = ctx.indent
            let textIndent = ctx.indent + 26 * z
            var childCtx = ctx
            childCtx.indent = textIndent
            childCtx.listDepth = depth + 1

            let itemSrc = itemSource(item)
            // An item with no text yet, "- " or "- [ ] ", still shows its marker, with a place for the caret.
            let children = Array(item.blockChildren)
            let bare = (children.first as? Paragraph).map { $0.childCount == 1 && $0.plainText.range(of: #"^\[[ xX]\]$"#, options: .regularExpression) != nil } ?? false
            let empty = children.isEmpty || (bare && children.count == 1 && item.checkbox == nil)
            let lead = empty ? nil : children.first as? Paragraph
            if empty || lead != nil {
                baseline = baselineOffset(textStyle, lineHeight: 1.6)
                let line = NSMutableAttributedString()
                if let box = item.checkbox ?? (bare ? .unchecked : nil) {
                    line.append(checkbox(box == .checked, style: textStyle, src: itemSrc?.box))
                } else {
                    line.append(NSAttributedString(string: markerText, attributes: attrs(markerStyle)))
                }
                line.append(NSAttributedString(string: "\t", attributes: attrs(textStyle)))
                if let lead {
                    let body = NSMutableAttributedString(attributedString: inlines(lead, textStyle))
                    if checked { body.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: body.length)) }
                    line.append(body)
                }
                let ps = with(paragraph(textStyle, lineHeight: 1.6, after: 2, ctx: ctx)) {
                    $0.firstLineHeadIndent = markerIndent
                    $0.headIndent = textIndent
                    $0.tabStops = [NSTextTab(textAlignment: .left, location: textIndent)]
                }
                appendParagraph(style: ps, line, ctx: ctx)
                if empty, let content = itemSrc?.content { out.addAttribute(.folioInsert, value: content, range: NSRange(location: out.length - 1, length: 1)) }
            }
            if !empty { for child in children.dropFirst(lead == nil ? 0 : 1) { block(child, childCtx) } }
        }
        if depth == 0 { setLastParagraphSpacing(12) }
    }

    static func ordinal(_ n: Int, depth: Int) -> String {
        switch depth % 3 {
        case 1: return String(UnicodeScalar(UInt8(96 + ((n - 1) % 26 + 1))))
        case 2: return roman(n)
        default: return "\(n)"
        }
    }

    static func roman(_ n: Int) -> String {
        let table: [(Int, String)] = [(1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"), (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")]
        var n = n, s = ""
        for (v, r) in table { while n >= v { s += r; n -= v } }
        return s
    }

    private static let itemMarker = try! NSRegularExpression(pattern: #"(?:[-*+]|\d{1,9}[.)])(?:[ \t]+(\[)[ xX]\])?[ \t]?"#)

    /// Where a list item's text starts in the source, and its `[ ]` if it has one.
    private func itemSource(_ item: ListItem) -> (content: Int, box: Int?)? {
        guard let start = sourceOffset(item.range?.lowerBound) else { return nil }
        let line = source.lineRange(for: NSRange(location: start, length: 0))
        guard let m = Self.itemMarker.firstMatch(in: source as String, options: .anchored, range: NSRange(location: start, length: line.upperBound - start)) else { return nil }
        let box = m.range(at: 1).location == NSNotFound ? nil : m.range(at: 1).location
        return (m.range.upperBound, box)
    }

    private func checkbox(_ checked: Bool, style: Style, src: Int?) -> NSAttributedString {
        let size = 15 * z
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { [pal] r in
            let path = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 4 * self.z, yRadius: 4 * self.z)
            if checked {
                pal.accent.setFill(); path.fill()
                let tick = NSBezierPath()
                tick.move(to: NSPoint(x: r.width * 0.27, y: r.height * 0.52))
                tick.line(to: NSPoint(x: r.width * 0.44, y: r.height * 0.33))
                tick.line(to: NSPoint(x: r.width * 0.74, y: r.height * 0.68))
                tick.lineWidth = 1.6 * self.z; tick.lineCapStyle = .round; tick.lineJoinStyle = .round
                NSColor.white.setStroke(); tick.stroke()
            } else {
                pal.faint.setStroke(); path.lineWidth = 1.2 * self.z; path.stroke()
            }
            return true
        }
        let a = NSTextAttachment()
        a.image = image
        let font = font(style)
        a.bounds = NSRect(x: 0, y: (font.capHeight - size) / 2, width: size, height: size)
        let s = NSMutableAttributedString(attachment: a)
        s.addAttributes([.baselineOffset: baseline], range: NSRange(location: 0, length: s.length))
        if let src { s.addAttribute(.folioTask, value: src, range: NSRange(location: 0, length: s.length)) }
        return s
    }

    // MARK: Quotes and alerts

    private static let alerts: [String: (String, String)] = [
        "NOTE": ("Note", "info.circle"), "TIP": ("Tip", "lightbulb"), "IMPORTANT": ("Important", "exclamationmark.bubble"),
        "WARNING": ("Warning", "exclamationmark.triangle"), "CAUTION": ("Caution", "exclamationmark.octagon"),
    ]

    private func quote(_ q: BlockQuote, _ ctx: Ctx) {
        let children = Array(q.blockChildren)
        // GitHub alert: > [!NOTE]
        if let first = children.first as? Paragraph, let text = (first.child(at: 0) as? Markdown.Text)?.string,
           let m = text.firstMatch(of: /^\[!([A-Za-z]+)\]/), let (label, symbol) = Self.alerts[m.1.uppercased()] {
            alert(label: label, symbol: symbol, first: first, rest: children.dropFirst(), ctx)
            return
        }
        // A single quoted line becomes a pull quote.
        if children.count == 1, let p = children.first as? Paragraph, let t = p.plainText.first, "“\"".contains(t) {
            let s = Style(size: 24, italic: true, color: pal.accent)
            appendParagraph(style: paragraph(s, lineHeight: 1.3, before: 6, after: 18, ctx: ctx), inlines(p, s), ctx: ctx)
            return
        }
        let b = FolioBlock(rule: pal.faint)
        b.setWidth(16 * z, type: .absoluteValueType, for: .padding, edge: .minX)
        b.setWidth(2 * z, type: .absoluteValueType, for: .padding, edge: .minY)
        b.setWidth(2 * z, type: .absoluteValueType, for: .padding, edge: .maxY)
        b.setWidth(16 * z, type: .absoluteValueType, for: .margin, edge: .maxY)
        var inner = ctx
        inner.blocks.append(b)
        inner.quote = true
        for (i, child) in children.enumerated() {
            // "— source" as the last line is the citation.
            if i == children.count - 1, i > 0, let p = child as? Paragraph, p.plainText.hasPrefix("—") || p.plainText.hasPrefix("--") {
                let s = Style(family: .sans, size: 11, color: pal.mute)
                appendParagraph(style: paragraph(s, lineHeight: 1.4, before: 2, after: 0, ctx: inner), NSAttributedString(string: p.plainText, attributes: attrs(s)), ctx: inner)
            } else {
                block(child, inner)
            }
        }
        setLastParagraphSpacing(0) // the block margin spaces it
    }

    private func alert(label: String, symbol: String, first: Paragraph, rest: ArraySlice<any BlockMarkup>, _ ctx: Ctx) {
        let card = FolioBlock(fill: pal.codebg, radius: 6 * z)
        card.setWidth(12 * z, type: .absoluteValueType, for: .margin, edge: .maxY)
        card.setWidth(16 * z, type: .absoluteValueType, for: .padding)
        card.setWidth(12 * z, type: .absoluteValueType, for: .padding, edge: .minY)
        card.setWidth(14 * z, type: .absoluteValueType, for: .padding, edge: .maxY)
        var inner = ctx
        inner.blocks.append(card)

        let labelStyle = Style(family: .sans, size: 11, weight: 600, color: pal.accent)
        let labelPS = paragraph(labelStyle, lineHeight: 1.4, after: 4, ctx: inner)
        let head = NSMutableAttributedString()
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 11 * z, weight: .medium).applying(.init(paletteColors: [pal.accent]))) {
            let a = NSTextAttachment()
            a.image = img
            a.bounds = NSRect(x: 0, y: -2 * z, width: img.size.width, height: img.size.height)
            head.append(NSAttributedString(attachment: a))
            head.append(NSAttributedString(string: "  ", attributes: attrs(labelStyle)))
        }
        head.append(NSAttributedString(string: label, attributes: attrs(labelStyle)))
        appendParagraph(style: labelPS, head, ctx: inner)

        // The first paragraph minus its [!TYPE] marker.
        let s = Style(size: 15, color: pal.body)
        let bodyPS = paragraph(s, lineHeight: 1.55, after: 4, ctx: inner)
        let body = NSMutableAttributedString(attributedString: inlines(first, s))
        if let r = body.string.range(of: #"^\[![A-Za-z]+\]\s*"#, options: .regularExpression) {
            let cut = NSRange(r, in: body.string)
            // The text left in the marker's source run keeps mapping to its own source.
            var run = NSRange()
            let src = Renderer.sourceOffset(body, at: cut.upperBound)
            if src != nil { body.attribute(.folioSrc, at: cut.upperBound, longestEffectiveRange: &run, in: NSRange(location: 0, length: body.length)) }
            body.deleteCharacters(in: cut)
            if let src { body.addAttribute(.folioSrc, value: src, range: NSRange(location: 0, length: run.upperBound - cut.upperBound)) }
        }
        if body.length > 0 { appendParagraph(style: bodyPS, body, ctx: inner) }
        for c in rest { block(c, inner) }
        setLastParagraphSpacing(0) // the block margin spaces it
    }

    // MARK: Code

    private func code(_ c: CodeBlock, _ ctx: Ctx) {
        let source = c.code.hasSuffix("\n") ? String(c.code.dropLast()) : c.code
        let index = codeBlocks.count
        codeBlocks.append(source)

        let card = FolioBlock(fill: pal.codebg, radius: 6 * z)
        card.setWidth(14 * z, type: .absoluteValueType, for: .padding)
        card.setWidth(18 * z, type: .absoluteValueType, for: .margin, edge: .maxY)
        var inner = ctx
        inner.blocks.append(card)
        let right = column * z - 30 * z

        // Header: language label and a Copy link.
        let headStyle = Style(family: .mono, size: 11, color: pal.mute)
        let hps = with(paragraph(headStyle, lineHeight: 1.4, after: 10, ctx: inner)) {
            $0.tabStops = [NSTextTab(textAlignment: .right, location: right - ctx.indent)]
        }
        let head = NSMutableAttributedString(string: (c.language ?? "").lowercased() + "\t", attributes: attrs(headStyle))
        var copyAttrs = attrs(Style(family: .sans, size: 11, color: pal.mute))
        copyAttrs[.folioCopy] = index
        copyAttrs[.cursor] = NSCursor.pointingHand
        head.append(NSAttributedString(string: "Copy", attributes: copyAttrs))
        appendParagraph(style: hps, head, ctx: inner)
        out.addAttribute(.folioNoCopy, value: true, range: NSRange(location: out.length - head.length - 1, length: head.length + 1)) // with its newline

        // Lines with numbers.
        let codeStyle = Style(family: .mono, size: 13, color: pal.ink)
        let numStyle = Style(family: .mono, size: 11, color: pal.mute.withAlphaComponent(0.6))
        let lines = source.components(separatedBy: "\n")
        let gutter = CGFloat(String(lines.count).count) * 8 * z + 14 * z
        // One paragraph per line, so wrapped lines indent past the number.
        let ps = with(paragraph(codeStyle, lineHeight: 1.6, after: 0, ctx: inner)) {
            $0.tabStops = [NSTextTab(textAlignment: .left, location: ctx.indent + gutter)]
            $0.headIndent = ctx.indent + gutter
            $0.lineBreakMode = .byCharWrapping
        }
        // Fenced code starts on the line after the fence.
        let first = (c.range?.lowerBound.line ?? 0) + (bodyLines.indices.contains((c.range?.lowerBound.line ?? 0) - 1)
            && bodyLines[(c.range?.lowerBound.line ?? 1) - 1].trimmingCharacters(in: .whitespaces).range(of: #"^(```|~~~)"#, options: .regularExpression) != nil ? 1 : 0)
        for (i, line) in lines.enumerated() {
            baseline = baselineOffset(codeStyle, lineHeight: 1.6)
            var num = attrs(numStyle)
            num[.folioNoCopy] = true
            let row = NSMutableAttributedString(string: "\(i + 1)\t", attributes: num)
            var base = attrs(codeStyle)
            // Only where the row is the source line as is (not inside a list or quote, whose prefix comes first).
            if let src = sourceOffset(SourceLocation(line: first + i, column: 1, source: nil)),
               src + line.utf16.count <= self.source.length, self.source.substring(with: NSRange(location: src, length: line.utf16.count)) == line {
                base[.folioSrc] = src
            }
            row.append(Highlighter.highlight(line, language: c.language, base: base, pal: pal))
            appendParagraph(style: ps, row, ctx: inner)
            if let src = base[.folioSrc] as? Int { // the end of the line, for typing on an empty one
                out.addAttribute(.folioInsert, value: src + line.utf16.count, range: NSRange(location: out.length - 1, length: 1))
            }
        }
        setLastParagraphSpacing(0) // the block margin spaces it
    }

    // MARK: Tables

    private func table(_ t: Table, _ ctx: Ctx) {
        let cols = t.maxColumnCount
        let table = NSTextTable()
        table.numberOfColumns = cols
        table.setContentWidth(100, type: .percentageValueType)
        table.collapsesBorders = true
        table.hidesEmptyCells = false

        let rows: [[Table.Cell]] = [Array(t.head.cells)] + t.body.rows.map { Array($0.cells) }
        // Numeric columns are right-aligned.
        let numeric: [Bool] = (0..<cols).map { col in
            let values = rows.dropFirst().compactMap { $0.count > col ? $0[col].plainText.trimmingCharacters(in: .whitespaces) : nil }.filter { !$0.isEmpty }
            return !values.isEmpty && values.allSatisfy { $0.range(of: #"^[\d\s.,:%×x+\-−]+$"#, options: .regularExpression) != nil }
        }

        for (r, row) in rows.enumerated() {
            for col in 0..<cols {
                let cell = NSTextTableBlock(table: table, startingRow: r, rowSpan: 1, startingColumn: col, columnSpan: 1)
                cell.setWidth(r == 0 ? 6 * z : 7 * z, type: .absoluteValueType, for: .padding, edge: .minY)
                cell.setWidth(7 * z, type: .absoluteValueType, for: .padding, edge: .maxY)
                cell.setWidth(col == 0 ? 0 : 6 * z, type: .absoluteValueType, for: .padding, edge: .minX)
                cell.setWidth(col == cols - 1 ? 0 : 6 * z, type: .absoluteValueType, for: .padding, edge: .maxX)
                cell.setWidth(r == 0 ? 0.75 * z : 0.5 * z, type: .absoluteValueType, for: .border, edge: .maxY)
                cell.setBorderColor(r == 0 ? pal.accent.withAlphaComponent(0.6) : pal.line, for: .maxY)

                let s = r == 0 ? Style(family: .sans, size: 10, weight: 500, color: pal.mute, tracking: 0.6) : Style(size: 15, color: pal.body)
                var inner = ctx
                inner.blocks.append(cell)
                let ps = with(paragraph(s, lineHeight: 1.4, after: 0, ctx: inner)) { $0.alignment = numeric[col] ? .right : .natural }
                let content = col < row.count ? inlines(row[col], s, codeInline: false) : NSAttributedString(string: "", attributes: attrs(s))
                appendParagraph(style: ps, content, ctx: inner)
            }
        }
        setLastParagraphSpacing(0)
        // Space after the table. Table margins aren't honoured here, so an 18 pt empty line outside it.
        appendParagraph(style: paragraph(Style(size: 18, color: pal.body), lineHeight: 1, after: 0, ctx: ctx), NSAttributedString(string: ""), ctx: ctx)
    }

    // MARK: Math, details, footnotes

    /// Math and footnote definitions are handled before cmark sees the text, since it would eat LaTeX
    /// backslashes. `$$` blocks become ```math fences and `$…$` becomes `$…$` code spans; line count is kept.
    static func preprocess(_ body: String) -> (String, [String: String]) {
        var lines = body.components(separatedBy: "\n")
        var notes: [String: String] = [:]
        var fence: String?
        var inMath = false
        for i in lines.indices {
            let t = lines[i].trimmingCharacters(in: .whitespaces)
            if let f = fence {
                if t.hasPrefix(f) { fence = nil }
                continue
            }
            if inMath {
                if t == "$$" { lines[i] = "```"; inMath = false }
                continue
            }
            if t.hasPrefix("```") || t.hasPrefix("~~~") { fence = String(t.prefix(3)); continue }
            if t == "$$" { lines[i] = "```math"; inMath = true; continue }
            if let m = lines[i].firstMatch(of: /^\[\^([^\]]+)\]:\s?(.*)$/) {
                notes[String(m.1)] = String(m.2)
                lines[i] = ""
                continue
            }
            if t.count > 4, t.hasPrefix("$$"), t.hasSuffix("$$") { lines[i] = "`" + t + "`"; continue }
            let ns = lines[i] as NSString
            lines[i] = inlineMath.stringByReplacingMatches(in: lines[i], range: NSRange(location: 0, length: ns.length), withTemplate: "`\\$$1\\$`")
        }
        return (lines.joined(separator: "\n"), notes)
    }

    private static let inlineMath = try! NSRegularExpression(pattern: #"(?<![\\$\w`])\$(?=\S)([^$\n`]+?)(?<=\S)\$(?![\w$])"#)

    private func inlineMath(_ latex: String, _ s: Style) -> NSAttributedString {
        guard let (image, descent) = MathRender.image(latex, size: s.size * z * 1.02, color: s.color, display: false) else {
            return NSAttributedString(string: latex, attributes: attrs(s))
        }
        let a = NSTextAttachment()
        a.image = image
        a.bounds = NSRect(x: 0, y: -descent, width: image.size.width, height: image.size.height)
        let str = NSMutableAttributedString(attachment: a)
        str.addAttributes([.baselineOffset: baseline, .toolTip: latex], range: NSRange(location: 0, length: str.length))
        return str
    }

    /// Display math, centred, with its equation number at the right edge.
    private func displayMath(_ latex: String, _ ctx: Ctx) {
        let latex = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let (image, descent) = MathRender.image(latex, size: 20 * z, color: pal.ink, display: true) else {
            let s = Style(family: .mono, size: 13, color: pal.body)
            appendParagraph(style: paragraph(s, lineHeight: 1.5, after: 12, ctx: ctx), NSAttributedString(string: latex, attributes: attrs(s)), ctx: ctx)
            return
        }
        equations += 1
        let width = column * z
        let s = Style(color: pal.ink)
        let ps = with(paragraph(s, lineHeight: 1, before: 8, after: 22, ctx: ctx)) {
            $0.minimumLineHeight = 0
            $0.maximumLineHeight = 0
            $0.tabStops = [NSTextTab(textAlignment: .center, location: (ctx.indent + width) / 2), NSTextTab(textAlignment: .right, location: width)]
        }
        baseline = 0
        let a = NSTextAttachment()
        a.image = image
        a.bounds = NSRect(x: 0, y: -descent, width: image.size.width, height: image.size.height)
        let line = NSMutableAttributedString(string: "\t", attributes: attrs(s))
        line.append(NSAttributedString(attachment: a))
        line.append(NSAttributedString(string: "\t(\(equations))", attributes: attrs(Style(family: .sans, size: 11, color: pal.mute))))
        line.addAttribute(.toolTip, value: latex, range: NSRange(location: 1, length: 1))
        appendParagraph(style: ps, line, ctx: ctx)
    }

    /// `<details>`: a bordered summary row with a chevron, collapsed by default; clicking it toggles.
    private func details(_ html: HTMLBlock, _ ctx: Ctx) {
        let index = detailsCount
        detailsCount += 1
        let raw = html.rawHTML
        let summary = raw.firstMatch(of: /(?is)<summary>(.*?)<\/summary>/).map { String($0.1).trimmingCharacters(in: .whitespacesAndNewlines) } ?? "Details"
        let open = expanded.contains(index)

        let row = FolioBlock(stroke: pal.line, radius: 6 * z)
        row.setWidth(14 * z, type: .absoluteValueType, for: .padding)
        row.setWidth(9 * z, type: .absoluteValueType, for: .padding, edge: .minY)
        row.setWidth(9 * z, type: .absoluteValueType, for: .padding, edge: .maxY)
        row.setWidth(open ? 10 * z : 16 * z, type: .absoluteValueType, for: .margin, edge: .maxY)
        var inner = ctx
        inner.blocks.append(row)
        let s = Style(size: 15, color: pal.ink)
        let ps = paragraph(s, lineHeight: 1.4, after: 0, ctx: inner)
        let text = NSMutableAttributedString(string: open ? "⌄" : "›", attributes: attrs(Style(family: .sans, size: 13, color: pal.mute)))
        text.append(NSAttributedString(string: "   " + summary, attributes: attrs(s)))
        text.addAttributes([.folioDetails: index, .cursor: NSCursor.pointingHand], range: NSRange(location: 0, length: text.length))
        appendParagraph(style: ps, text, ctx: inner)

        // Content after the summary inside this same HTML block (no blank line before it).
        let rest = raw.replacing(/(?is).*<\/summary>/, with: "").replacing(/(?i)<\/details>/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        if open, !rest.isEmpty {
            let b = bodyStyle
            appendParagraph(style: paragraph(b, lineHeight: 1.6, after: 12, ctx: ctx), NSAttributedString(string: rest, attributes: attrs(b)), ctx: ctx)
        }
        if !open, raw.range(of: "</details>", options: .caseInsensitive) == nil { hiding = true }
    }

    /// Footnotes collected at the end under a small NOTES label.
    private func footnotes() {
        guard !noteOrder.isEmpty else { return }
        let label = Style(family: .sans, size: 10, weight: 600, color: pal.mute, tracking: 1)
        appendParagraph(style: paragraph(label, lineHeight: 1.4, before: 18, after: 8), NSAttributedString(string: "NOTES", attributes: attrs(label)), ctx: Ctx())
        let s = Style(size: 14, color: pal.mute)
        for (i, id) in noteOrder.enumerated() {
            let ps = with(paragraph(s, lineHeight: 1.5, after: 4)) {
                $0.headIndent = 20 * z
                $0.tabStops = [NSTextTab(textAlignment: .left, location: 20 * z)]
            }
            let line = NSMutableAttributedString(string: "\(i + 1).\t", attributes: attrs(Style(family: .sans, size: 11, color: pal.mute)))
            line.append(textRuns(notes[id] ?? "", s))
            appendParagraph(style: ps, line, ctx: Ctx())
        }
    }

    // MARK: Images

    private func figure(_ img: Markdown.Image, _ ctx: Ctx) {
        let width = column * z - ctx.indent
        let path = img.source ?? ""
        let url = URL(string: path).flatMap { $0.scheme == nil ? nil : $0 } ?? baseURL.map { URL(fileURLWithPath: path, relativeTo: $0.deletingLastPathComponent()) }
        let caption = img.title ?? img.plainText

        let a = NSTextAttachment()
        if let url, url.isFileURL, let image = NSImage(contentsOf: url) {
            let h = width * image.size.height / max(image.size.width, 1)
            a.image = Self.rounded(image, size: NSSize(width: width, height: h), radius: 6 * z)
            a.bounds = NSRect(x: 0, y: 0, width: width, height: h)
        } else {
            let remote = url.map { !$0.isFileURL } ?? false
            a.image = missingImage(path: path, remote: remote, size: NSSize(width: width, height: 116 * z))
            a.bounds = NSRect(x: 0, y: 0, width: width, height: 116 * z)
        }
        baseline = 0
        let ps = with(paragraph(bodyStyle, lineHeight: 1, after: caption.isEmpty ? 16 : 8, ctx: ctx)) {
            $0.minimumLineHeight = 0; $0.maximumLineHeight = 0; $0.alignment = .center
        }
        appendParagraph(style: ps, NSAttributedString(attachment: a), ctx: ctx)
        if !caption.isEmpty {
            let s = Style(size: 13, italic: true, color: pal.mute)
            let cps = with(paragraph(s, lineHeight: 1.4, after: 16, ctx: ctx)) { $0.alignment = .center }
            appendParagraph(style: cps, NSAttributedString(string: caption, attributes: attrs(s)), ctx: ctx)
        }
    }

    private static func rounded(_ image: NSImage, size: NSSize, radius: CGFloat) -> NSImage {
        NSImage(size: size, flipped: false) { r in
            NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).addClip()
            image.draw(in: r)
            return true
        }
    }

    private func missingImage(path: String, remote: Bool, size: NSSize) -> NSImage {
        let pal = pal, z = z
        return NSImage(size: size, flipped: false) { r in
            let border = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 6 * z, yRadius: 6 * z)
            border.setLineDash([4 * z, 3 * z], count: 2, phase: 0)
            border.lineWidth = 1
            pal.faint.setStroke(); border.stroke()
            let para = NSMutableParagraphStyle(); para.alignment = .center
            if let icon = NSImage(systemSymbolName: remote ? "globe" : "photo.badge.exclamationmark", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 14 * z, weight: .regular).applying(.init(paletteColors: [pal.mute]))) {
                icon.draw(in: NSRect(x: r.midX - icon.size.width / 2, y: r.midY + 8 * z, width: icon.size.width, height: icon.size.height))
            }
            (path as NSString).draw(in: NSRect(x: 0, y: r.midY - 14 * z, width: r.width, height: 18 * z),
                                    withAttributes: [.font: Fonts.mono(11 * z), .foregroundColor: pal.ink, .paragraphStyle: para])
            let note = remote ? "Remote images are off for this file" : "File not found next to this document"
            (note as NSString).draw(in: NSRect(x: 0, y: r.midY - 32 * z, width: r.width, height: 16 * z),
                                    withAttributes: [.font: Fonts.sans(10 * z), .foregroundColor: pal.mute, .paragraphStyle: para])
            return true
        }
    }

    // MARK: Inlines

    private func inlines(_ m: Markup, _ s: Style, codeInline: Bool = true) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var htmlStack: [String] = []  // open <kbd>/<sub>/<sup>/<mark> tags
        func walk(_ m: Markup, _ s: Style) {
            switch m {
            case let t as Markdown.Text:
                result.append(textRuns(t.string, s, src: sourceOffset(t.range?.lowerBound)))
            case let e as Emphasis:
                var s = s; s.italic.toggle()
                for c in e.children { walk(c, s) }
            case let b as Strong:
                var s = s; s.weight = s.family == .serif ? 600 : 650
                if s.color == pal.body { s.color = pal.ink }
                for c in b.children { walk(c, s) }
            case let st as Strikethrough:
                let start = result.length
                var s = s; s.color = pal.mute
                for c in st.children { walk(c, s) }
                result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: start, length: result.length - start))
            case let c as InlineCode where c.code.count > 2 && c.code.hasPrefix("$") && c.code.hasSuffix("$"):
                result.append(inlineMath(String(c.code.dropFirst().dropLast()), s))
            case let c as InlineCode:
                var cs = s; cs.family = .mono; cs.size = s.size * 0.8; cs.color = pal.ink; cs.weight = 400; cs.italic = false
                var a = attrs(cs)
                // Thin spaces either side, widened so the code's background can grow sideways (PageLayoutManager).
                var gap = attrs(s); gap[.kern] = Self.codeSide(cs.size * z) / 2
                if codeInline {
                    a[.backgroundColor] = pal.page.blended(withFraction: 0.1, of: pal.accent) ?? pal.codebg // a light tint of the theme colour
                    result.append(NSAttributedString(string: "\u{2009}", attributes: gap))
                }
                if let start = sourceOffset(c.range?.lowerBound) { a[.folioSrc] = start + 1 } // past the backtick
                result.append(NSAttributedString(string: c.code, attributes: a))
                if codeInline { result.append(NSAttributedString(string: "\u{2009}", attributes: gap)) }
            case let l as Link:
                let start = result.length
                var s = s; s.color = pal.accent
                for c in l.children { walk(c, s) }
                if let d = l.destination, let url = URL(string: d, relativeTo: d.hasPrefix("#") ? nil : baseURL) {
                    result.addAttribute(.link, value: url, range: NSRange(location: start, length: result.length - start))
                }
            case let img as Markdown.Image:
                result.append(NSAttributedString(string: img.plainText, attributes: attrs(s)))
            case let h as InlineHTML:
                let tag = h.rawHTML.lowercased().trimmingCharacters(in: .whitespaces)
                switch tag {
                case "<kbd>", "<sub>", "<sup>", "<mark>":
                    htmlStack.append(tag)
                case "</kbd>", "</sub>", "</sup>", "</mark>":
                    _ = htmlStack.popLast()
                case "<br>", "<br/>", "<br />":
                    result.append(NSAttributedString(string: "\u{2028}", attributes: attrs(s)))
                default:
                    break // other inline HTML is dropped
                }
            case is SoftBreak:
                result.append(NSAttributedString(string: " ", attributes: attrs(s)))
            case is LineBreak:
                result.append(NSAttributedString(string: "\u{2028}", attributes: attrs(s)))
            default:
                for c in m.children { walk(c, s) }
            }
        }
        // Inline HTML tags arrive as siblings, so styles they open apply to the following siblings.
        func walkChildren(_ m: Markup, _ s: Style) {
            for c in m.children {
                let start = result.length
                if c is InlineHTML { walk(c, s); continue }
                walk(c, s)
                if let tag = htmlStack.last {
                    let r = NSRange(location: start, length: result.length - start)
                    applyTag(tag, to: result, range: r, base: s)
                }
            }
        }
        if m is Paragraph || m is Heading || m is Table.Cell || m is Emphasis || m is Strong {
            walkChildren(m, s)
        } else {
            walk(m, s)
        }
        return result
    }

    private func applyTag(_ tag: String, to str: NSMutableAttributedString, range r: NSRange, base: Style) {
        guard r.length > 0 else { return }
        switch tag {
        case "<kbd>":
            str.replaceCharacters(in: r, with: keyCap(str.attributedSubstring(from: r).string, base: base))
        case "<sub>", "<sup>":
            var k = base; k.size = base.size * 0.7
            var a = attrs(k)
            a[.baselineOffset] = baseline + (tag == "<sup>" ? base.size * 0.35 : -base.size * 0.15) * z
            str.addAttributes(a, range: r)
        case "<mark>":
            str.addAttribute(.backgroundColor, value: pal.hilite, range: r)
        default: break
        }
    }

    /// `<kbd>` as a key cap: an image, so the box sits exactly around the label.
    private func keyCap(_ label: String, base: Style) -> NSAttributedString {
        let font = Fonts.sans(11 * z, 500)
        let ink = pal.ink, z = z
        let textSize = (label as NSString).size(withAttributes: [.font: font])
        let size = NSSize(width: max(18 * z, ceil(textSize.width) + 10 * z), height: 19 * z)
        let image = NSImage(size: size, flipped: false) { r in
            let path = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 1), xRadius: 4 * z, yRadius: 4 * z)
            ink.withAlphaComponent(0.04).setFill(); path.fill()
            ink.withAlphaComponent(0.2).setStroke(); path.lineWidth = 1; path.stroke()
            (label as NSString).draw(at: NSPoint(x: (r.width - textSize.width) / 2, y: (r.height - textSize.height) / 2 + 0.5),
                                     withAttributes: [.font: font, .foregroundColor: ink])
            return true
        }
        let a = NSTextAttachment()
        a.image = image
        a.bounds = NSRect(x: 0, y: -5 * z, width: size.width, height: size.height)
        let s = NSMutableAttributedString(attachment: a)
        s.addAttributes([.baselineOffset: baseline, .toolTip: label], range: NSRange(location: 0, length: s.length))
        return s
    }

    /// Plain text, plus the inline extras cmark doesn't know: ==highlight== and footnote markers [^id].
    private func textRuns(_ text: String, _ s: Style, src: Int? = nil) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var rest = Substring(text)
        // Attributes for a piece of `text` starting at `index`, tagged with its source offset.
        func tagged(_ a: [NSAttributedString.Key: Any], _ index: String.Index) -> [NSAttributedString.Key: Any] {
            var a = a
            if let src { a[.folioSrc] = src + text.utf16.distance(from: text.startIndex, to: index) }
            return a
        }
        while let m = rest.firstMatch(of: /==([^=]+)==|\[\^([^\]\s]+)\]/) {
            result.append(NSAttributedString(string: String(rest[..<m.range.lowerBound]), attributes: tagged(attrs(s), rest.startIndex)))
            if let hl = m.1 {
                var a = attrs(s)
                a[.backgroundColor] = pal.hilite
                result.append(NSAttributedString(string: String(hl), attributes: tagged(a, hl.startIndex)))
            } else if let id = m.2.map(String.init), let note = notes[id] {
                if !noteOrder.contains(id) { noteOrder.append(id) }
                var k = s; k.family = .sans; k.size = s.size * 0.62; k.color = pal.accent; k.italic = false; k.weight = 500
                var a = attrs(k)
                a[.baselineOffset] = baseline + s.size * 0.38 * z
                a[.toolTip] = note
                result.append(NSAttributedString(string: "\u{2009}\(noteOrder.firstIndex(of: id)! + 1)", attributes: a))
            } else {
                result.append(NSAttributedString(string: String(m.0), attributes: attrs(s)))
            }
            rest = rest[m.range.upperBound...]
        }
        result.append(NSAttributedString(string: String(rest), attributes: tagged(attrs(s), rest.startIndex)))
        return result
    }

    // MARK: Source offsets

    /// The source offset of a cmark location (1-based line, UTF-8 column) in the body.
    private func sourceOffset(_ loc: SourceLocation?) -> Int? {
        guard let loc, bodyLines.indices.contains(loc.line - 1), sourceLineStarts.indices.contains(loc.line - 1 + lineOffset) else { return nil }
        let prefix = bodyLines[loc.line - 1].utf8.prefix(max(0, loc.column - 1))
        return sourceLineStarts[loc.line - 1 + lineOffset] + String(decoding: prefix, as: UTF8.self).utf16.count
    }

    /// The source offset of character `i` of rendered text, if it came from the source.
    static func sourceOffset(_ text: NSAttributedString, at i: Int) -> Int? {
        guard i >= 0, i < text.length else { return nil }
        var run = NSRange()
        guard let base = text.attribute(.folioSrc, at: i, longestEffectiveRange: &run, in: NSRange(location: 0, length: text.length)) as? Int else { return nil }
        return base + i - run.location
    }

    // MARK: Attributes

    func font(_ s: Style) -> NSFont {
        switch s.family {
        case .serif: Fonts.serif(s.size * z, s.weight, italic: s.italic)
        case .sans: Fonts.sans(s.size * z, s.weight)
        case .mono: Fonts.mono(s.size * z, bold: s.weight >= 600)
        }
    }

    private func attrs(_ s: Style) -> [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [.font: font(s), .foregroundColor: s.color, .baselineOffset: baseline]
        if s.tracking != 0 { a[.kern] = s.tracking * z }
        if s.family == .mono { a[.ligature] = 0 }
        return a
    }

    private func baselineOffset(_ s: Style, lineHeight: CGFloat) -> CGFloat {
        let f = font(s)
        let natural = f.ascender - f.descender
        return max(0, (s.size * z * lineHeight - natural) / 2)
    }

    private func paragraph(_ s: Style, lineHeight: CGFloat, before: CGFloat = 0, after: CGFloat, ctx: Ctx = Ctx()) -> NSMutableParagraphStyle {
        let ps = NSMutableParagraphStyle()
        let lh = s.size * z * lineHeight
        ps.minimumLineHeight = lh
        ps.maximumLineHeight = lh
        ps.paragraphSpacingBefore = before * z
        ps.paragraphSpacing = after * z
        ps.firstLineHeadIndent = ctx.indent
        ps.headIndent = ctx.indent
        ps.textBlocks = ctx.blocks
        baseline = baselineOffset(s, lineHeight: lineHeight)
        return ps
    }

    private func with(_ ps: NSParagraphStyle, _ f: (NSMutableParagraphStyle) -> Void) -> NSMutableParagraphStyle {
        let m = ps.mutableCopy() as! NSMutableParagraphStyle
        f(m)
        return m
    }

    private func appendParagraph(style: NSParagraphStyle, _ content: NSAttributedString, ctx: Ctx) {
        let s = NSMutableAttributedString(attributedString: content)
        if s.string.hasPrefix("\n") == false, content.length > 0, let font = content.attribute(.font, at: content.length - 1, effectiveRange: nil) {
            s.append(NSAttributedString(string: "\n", attributes: [.font: font]))
        } else {
            s.append(NSAttributedString(string: "\n"))
        }
        s.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: s.length))
        out.append(s)
    }

    /// An empty body paragraph whose caret types at source offset `src`: a paragraph just started with Return.
    func emptyParagraph(src: Int) -> NSAttributedString {
        let s = bodyStyle
        let ps = paragraph(s, lineHeight: 1.6, after: 12) // sets the baseline offset attrs() uses
        var a = attrs(s)
        a[.paragraphStyle] = ps
        a[.folioInsert] = src
        return NSAttributedString(string: "\n", attributes: a)
    }

    private func setLastParagraphSpacing(_ value: CGFloat) {
        guard out.length > 0, let ps = out.attribute(.paragraphStyle, at: out.length - 1, effectiveRange: nil) as? NSParagraphStyle else { return }
        let range = (out.string as NSString).paragraphRange(for: NSRange(location: out.length - 1, length: 0))
        out.addAttribute(.paragraphStyle, value: with(ps) { $0.paragraphSpacing = value * z }, range: range)
    }

    private func trimTrailingNewline() {
        // Kept when it's an empty item's place for the caret.
        if out.string.hasSuffix("\n"), out.attribute(.folioInsert, at: out.length - 1, effectiveRange: nil) == nil {
            out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1))
        }
    }

    static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMMM d, yyyy"
        return f
    }()

    static func prettyDate(_ s: String) -> String {
        let iso = DateFormatter()
        iso.dateFormat = "yyyy-MM-dd"
        return iso.date(from: String(s.prefix(10))).map { dateFormat.string(from: $0) } ?? s
    }
}

/// A full-width text block that draws its own background inside its margins:
/// a rounded fill (code blocks, alert cards) or a left rule (quotes).
final class FolioBlock: NSTextBlock {
    let fill: NSColor?
    let rule: NSColor?
    let stroke: NSColor?
    let radius: CGFloat

    init(fill: NSColor? = nil, rule: NSColor? = nil, stroke: NSColor? = nil, radius: CGFloat = 0) {
        self.fill = fill
        self.rule = rule
        self.stroke = stroke
        self.radius = radius
        super.init()
        setValue(100, type: .percentageValueType, for: .width)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func drawBackground(withFrame frameRect: NSRect, in controlView: NSView?, characterRange: NSRange, layoutManager: NSLayoutManager) {
        let top = width(for: .margin, edge: .minY), bottom = width(for: .margin, edge: .maxY)
        let r = NSRect(x: frameRect.minX, y: frameRect.minY + top, width: frameRect.width, height: frameRect.height - top - bottom)
        if let fill {
            fill.setFill()
            NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
        }
        if let stroke {
            stroke.setStroke()
            let path = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
            path.lineWidth = 1
            path.stroke()
        }
        if let rule {
            rule.setFill()
            NSRect(x: r.minX, y: r.minY, width: 2, height: r.height).fill()
        }
    }
}
