import AppKit

/// The source after an edit, with the caret (and selection length) to show in it. Offsets are UTF-16, into the source.
struct Change: Equatable {
    var source: String
    var caret: Int
    var length = 0
    var empty: Int?  // a new empty paragraph to show here, where Markdown keeps only blank lines
}

/// In-place editing (PRD §16): the page stays rendered, and every keystroke is made to the Markdown source instead,
/// through the `.folioSrc` offsets the renderer tags text with. Text that doesn't map back (list markers, math,
/// footnote numbers) can't be typed into, and a run whose text doesn't match its source is never edited.
enum Editor {
    // MARK: Rendered text ↔ source

    /// The source offset of rendered character `i`, if its run's text matches the source there.
    static func mapped(_ i: Int, in text: NSAttributedString, source: NSString) -> Int? {
        guard i >= 0, i < text.length else { return nil }
        var run = NSRange()
        guard let s = text.attribute(.folioSrc, at: i, longestEffectiveRange: &run, in: NSRange(location: 0, length: text.length)) as? Int,
              s >= 0, s + run.length <= source.length,
              text.attributedSubstring(from: run).string.caseInsensitiveCompare(source.substring(with: NSRange(location: s, length: run.length))) == .orderedSame
        else { return nil }
        return s + i - run.location
    }

    /// Where a caret at rendered index `i` types in the source: after the character before it (so typing at the end
    /// of a bold word stays bold), else before the one after it.
    static func sourceCaret(_ i: Int, in text: NSAttributedString, source: NSString) -> Int? {
        if let off = mapped(i - 1, in: text, source: source) { return off + 1 }
        if i < text.length, let off = text.attribute(.folioInsert, at: i, effectiveRange: nil) as? Int { return off }
        if let off = mapped(i, in: text, source: source) { return off }
        // An empty document has no text to map: type at its end.
        if source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return source.length }
        return nil
    }

    /// Where source offset `off` shows in the rendered text, as a caret position.
    static func renderedCaret(_ off: Int, in text: NSAttributedString) -> Int? {
        let all = NSRange(location: 0, length: text.length)
        var after: Int?, before: Int?, insert: Int?
        text.enumerateAttribute(.folioSrc, in: all) { value, r, stop in
            guard let s = value as? Int else { return }
            if s < off, off <= s + r.length { after = r.location + off - s; stop.pointee = true }
            else if s == off, before == nil { before = r.location }
        }
        if let after { return after }
        text.enumerateAttribute(.folioInsert, in: all) { value, r, stop in
            if value as? Int == off { insert = r.location; stop.pointee = true }
        }
        return insert ?? before
    }

    /// A caret after spaces that rendering drops, at the end of a line: the source offset where they start, if the
    /// text before them is on the page.
    static func droppedSpaces(before off: Int, in text: NSAttributedString, source: NSString) -> Int? {
        var start = off
        while start > 0, [0x20, 0x09].contains(source.character(at: start - 1)) { start -= 1 }
        return start < off && renderedCaret(start, in: text) != nil ? start : nil
    }

    /// Where an empty paragraph for a caret at source `off` goes: the start of the first block after it, or nil for the end.
    static func placeholderLocation(_ off: Int, in text: NSAttributedString) -> Int? {
        var first: Int?
        for key in [NSAttributedString.Key.folioSrc, .folioInsert] {
            text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, r, _ in
                if let s = value as? Int, s >= off, r.location < (first ?? .max) { first = r.location }
            }
        }
        return first.map { (text.string as NSString).paragraphRange(for: NSRange(location: $0, length: 0)).location }
    }

    /// The source ranges of the text in rendered range `r`, and whether no unmapped text lies between them.
    /// Nil if part of it maps to source that doesn't match.
    static func segments(_ r: NSRange, in text: NSAttributedString, source: NSString) -> (ranges: [NSRange], contiguous: Bool)? {
        var out: [NSRange] = []
        var contiguous = true, ok = true
        text.enumerateAttribute(.folioSrc, in: r) { value, sub, stop in
            guard value != nil else { contiguous = false; return }
            guard let a = mapped(sub.location, in: text, source: source) else { ok = false; stop.pointee = true; return }
            out.append(NSRange(location: a, length: sub.length))
        }
        return ok && !out.isEmpty ? (out, contiguous) : nil
    }

    // MARK: Edits

    /// Typing, pasting or deleting over rendered range `r`. Within one run of text, the Markdown around each piece
    /// is kept, so replacing a bold word keeps it bold; across paragraphs, everything between is replaced.
    static func replace(_ r: NSRange, with s: String, in text: NSAttributedString, source: NSString) -> Change? {
        if r.length == 0 {
            guard let off = sourceCaret(r.location, in: text, source: source) else { return nil }
            return apply([(NSRange(location: off, length: 0), s)], to: source, caret: off)
        }
        guard let (segs, contiguous) = segments(r, in: text, source: source) else { return nil }
        if contiguous {
            return apply([(segs[0], s)] + segs.dropFirst().map { ($0, "") }, to: source, caret: segs[0].upperBound)
        }
        // Across blocks: only when what lies between is markup and space, never text the page doesn't show.
        for (a, b) in zip(segs, segs.dropFirst()) where b.location > a.upperBound {
            let gap = source.substring(with: NSRange(location: a.upperBound, length: b.location - a.upperBound))
            if gap.range(of: #"^(?:[\s#>*_~`+!|\-\[\]]|\d+[.)]|\]\([^)]*\)|\[[ xX]\])*$"#, options: .regularExpression) == nil { return nil }
        }
        let all = NSRange(location: segs[0].location, length: segs.last!.upperBound - segs[0].location)
        return apply([(all, s)], to: source, caret: all.upperBound)
    }

    /// Return: a new list item like this one, a new paragraph, or a new line in code. On an empty item it leaves the list.
    static func newline(at off: Int, in source: NSString) -> Change? {
        if inCode(off, source) { return apply([(NSRange(location: off, length: 0), "\n")], to: source, caret: off) }
        let line = Line(at: off, in: source)
        // Markup next to the caret stays with its text: the closing * of italics or ](url) of a link at the end of
        // the line, the opening * at its start.
        var off = off
        if source.substring(with: NSRange(location: off, length: line.end - off)).range(of: #"^(?:[*_~`\]]|\]\([^)\s]*\))*[ \t]*$"#, options: .regularExpression) != nil {
            off = line.end
        } else if off > line.content, source.substring(with: NSRange(location: line.content, length: off - line.content)).range(of: #"^[*_~`\[]+$"#, options: .regularExpression) != nil {
            off = line.content
        }
        let content = source.substring(with: NSRange(location: line.content, length: line.end - line.content))
        let empty = content.trimmingCharacters(in: .whitespaces).isEmpty
        let blockStart = off == line.content && (line.start == 0 || Line(at: line.start - 1, in: source).isBlank)
        switch line.kind {
        case .table:
            return nil
        case .list:
            if empty { return line.indent > 0 ? indent(at: off, out: true, in: source) : unprefix(line, caret: off, in: source) }
            var marker = source.substring(with: line.marker!)
            if let n = Int(marker.dropLast()) { marker = "\(n + 1)\(marker.last!)" }
            let next = "\n" + String(repeating: " ", count: line.indent) + marker + " " + (line.box == nil ? "" : "[ ] ")
            return apply([(NSRange(location: off, length: 0), next)], to: source, caret: off)
        case .quote:
            if empty { return unprefix(line, caret: off, in: source) }
            let prefix = source.substring(with: NSRange(location: line.start, length: line.content - line.start))
            return apply([(NSRange(location: off, length: 0), "\n>\n" + prefix)], to: source, caret: off)
        case .heading where off <= line.content && !empty, .plain where blockStart && !empty:
            // At the start of a block: an empty paragraph above it, the caret stays with the text.
            var c = apply([(NSRange(location: line.start, length: 0), "\n\n")], to: source, caret: off)
            c.empty = line.start
            return c
        default:
            return apply([(NSRange(location: off, length: 0), "\n\n")], to: source, caret: off)
        }
    }

    /// Backspace where the character before the caret isn't source text: at the start of a list item, heading or
    /// quote it becomes a plain paragraph; at the start of a paragraph it joins the one before.
    static func joinBackward(at off: Int, in source: NSString) -> Change? {
        if inCode(off, source) {
            guard off > 0, source.character(at: off - 1) == 0x0A, !Line(at: off - 1, in: source).isFence else { return nil }
            return apply([(NSRange(location: off - 1, length: 1), "")], to: source, caret: off)
        }
        let line = Line(at: off, in: source)
        if line.kind != .plain, line.kind != .table, off <= line.content { return unprefix(line, caret: off, in: source) }
        // In an empty paragraph after another: just that one goes.
        if line.isBlank, off >= 2, source.substring(with: NSRange(location: off - 2, length: 2)) == "\n\n", off - 2 > 0, source.character(at: off - 3) == 0x0A {
            return apply([(NSRange(location: off - 2, length: 2), "")], to: source, caret: off)
        }
        var p = off - 1
        while p >= 0, isSpace(source.character(at: p)) { p -= 1 }
        guard p >= 0, p + 1 < off, !Line(at: p, in: source).isBlockSyntax else { return nil }
        return apply([(NSRange(location: p + 1, length: off - p - 1), "")], to: source, caret: off)
    }

    /// Forward delete where the next character isn't source text: joins the next paragraph or item onto this one.
    static func joinForward(at off: Int, in source: NSString) -> Change? {
        if inCode(off, source) {
            guard off < source.length, source.character(at: off) == 0x0A, !Line(at: off + 1, in: source).isFence else { return nil }
            return apply([(NSRange(location: off, length: 1), "")], to: source, caret: off)
        }
        var n = off
        while n < source.length, isSpace(source.character(at: n)) { n += 1 }
        guard n < source.length, n > off else { return nil }
        let next = Line(at: n, in: source)
        guard !next.isBlockSyntax else { return nil }
        let end = next.kind == .plain ? n : next.content // its list marker, # or > goes too
        return apply([(NSRange(location: off, length: end - off), "")], to: source, caret: off)
    }

    /// Tab nests a list item under the one above it; Shift-Tab moves it back out. Tab in code inserts a tab.
    static func indent(at off: Int, out: Bool, in source: NSString) -> Change? {
        if inCode(off, source) { return out ? nil : apply([(NSRange(location: off, length: 0), "\t")], to: source, caret: off) }
        let line = Line(at: off, in: source)
        guard line.kind == .list else { return nil }
        var target: Int?
        var l = line
        while l.start > 0 {
            l = Line(at: l.start - 1, in: source)
            if l.kind == .list {
                if out, l.indent < line.indent { target = l.indent; break }
                if !out, l.indent == line.indent { target = l.markerEnd - l.start; break }
                if l.indent < line.indent { break }
            } else if !l.isBlank, l.indent <= line.indent {
                break
            }
        }
        if out, target == nil, line.indent > 0 { target = 0 }
        guard let target else { return nil }
        var edits = [(NSRange(location: line.start, length: line.indent), String(repeating: " ", count: target))]
        // A newly nested numbered item starts its own list at 1.
        if !out, let m = line.marker, Int(source.substring(with: m).dropLast()) != nil {
            edits.append((NSRange(location: m.location, length: m.length - 1), "1"))
        }
        return apply(edits, to: source, caret: off)
    }

    /// ⌘T: lines become to-dos; to-dos go back to plain list items.
    static func toggleTask(from a: Int, to b: Int, in source: NSString) -> Change? {
        var edits: [(NSRange, String)] = []
        var at = a
        repeat {
            let line = Line(at: at, in: source)
            if line.kind == .list {
                if let box = line.box {
                    edits.append((NSRange(location: box, length: line.content - box), ""))
                } else {
                    edits.append((NSRange(location: line.markerEnd, length: 0), "[ ] "))
                }
            } else if !line.isBlank || a == b {
                let at = line.kind == .quote ? line.content : line.start + line.indent
                edits.append((NSRange(location: at, length: 0), "- [ ] "))
            }
            at = line.end + 1
        } while at <= b && at <= source.length
        return edits.isEmpty ? nil : apply(edits, to: source, caret: a)
    }

    /// Clicking a to-do's checkbox: `[ ]` ⇄ `[x]`.
    static func toggleCheckbox(at bracket: Int, in source: NSString) -> Change? {
        guard bracket + 2 < source.length, source.character(at: bracket) == 0x5B else { return nil } // [
        let checked = source.character(at: bracket + 1) != 0x20
        return apply([(NSRange(location: bracket + 1, length: 1), checked ? " " : "x")], to: source, caret: Line(at: bracket, in: source).content)
    }

    /// ⌘B / ⌘I: wraps the source range in `marker` (** or *), or unwraps it if it's already wrapped. Keeps it selected.
    static func wrap(_ range: NSRange, marker: String, in source: NSString) -> Change? {
        var r = range
        while r.length > 0, isSpace(source.character(at: r.location)) { r = NSRange(location: r.location + 1, length: r.length - 1) }
        while r.length > 0, isSpace(source.character(at: r.upperBound - 1)) { r.length -= 1 }
        guard r.length > 0 else { return nil }
        let m = marker as NSString
        let n = m.length
        func at(_ i: Int) -> String { i >= 0 && i < source.length ? source.substring(with: NSRange(location: i, length: 1)) : "" }
        let wrapped = r.location >= n && r.upperBound + n <= source.length
            && source.substring(with: NSRange(location: r.location - n, length: n)) == marker
            && source.substring(with: NSRange(location: r.upperBound, length: n)) == marker
            && (n == 2 || (at(r.location - 2) != "*" && at(r.upperBound + 1) != "*")) // a single * that isn't half of **
        var c: Change
        if wrapped {
            c = apply([(NSRange(location: r.location - n, length: n), ""), (NSRange(location: r.upperBound, length: n), "")], to: source, caret: 0)
            c.caret = r.location - n
        } else {
            c = apply([(NSRange(location: r.location, length: 0), marker), (NSRange(location: r.upperBound, length: 0), marker)], to: source, caret: 0)
            c.caret = r.location + n
        }
        c.length = r.length
        return c
    }

    // MARK: Helpers

    /// Applies non-overlapping replacements, moving the caret with the text around it.
    static func apply(_ edits: [(NSRange, String)], to source: NSString, caret: Int) -> Change {
        let out = NSMutableString(string: source)
        var caret = caret
        // Last first; at one offset, the replacement before an insertion there.
        for (r, s) in edits.sorted(by: { ($0.0.location, $0.0.length) > ($1.0.location, $1.0.length) }) {
            out.replaceCharacters(in: r, with: s)
            let n = (s as NSString).length
            if caret >= r.upperBound { caret += n - r.length } else if caret > r.location { caret = r.location + n }
        }
        return Change(source: out as String, caret: caret)
    }

    /// A list item, heading or quote back to a plain paragraph, set apart from the line above so it doesn't join it.
    private static func unprefix(_ line: Line, caret: Int, in source: NSString) -> Change {
        let above = line.start > 0 ? Line(at: line.start - 1, in: source) : nil
        let gap = above.map { !$0.isBlank } ?? false
        return apply([(NSRange(location: line.start, length: line.content - line.start), gap ? "\n" : "")], to: source, caret: caret)
    }

    private static func isSpace(_ c: unichar) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D }

    /// Inside a fenced code block, not on its fences.
    static func inCode(_ off: Int, _ source: NSString) -> Bool {
        var fence: String?
        var at = 0
        while at < source.length {
            let r = source.lineRange(for: NSRange(location: at, length: 0))
            let t = source.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
            let isFence = t.hasPrefix("```") || t.hasPrefix("~~~")
            if off >= r.location, off < r.upperBound || r.upperBound == source.length {
                return fence != nil && !isFence
            }
            if let f = fence { if t.hasPrefix(f) { fence = nil } } else if isFence { fence = String(t.prefix(3)) }
            at = r.upperBound
        }
        return false
    }
}

/// One source line and its Markdown prefix: indentation, then a list marker (and `[ ]`), a heading's #s or a quote's >.
struct Line {
    enum Kind { case plain, list, heading, quote, table }
    var start: Int, end: Int  // end excludes the newline
    var indent: Int           // leading spaces and tabs
    var content: Int          // where the text after the prefix starts
    var kind = Kind.plain
    var marker: NSRange?      // "-", "*", "+", "1." or "1)"
    var markerEnd = 0         // after the marker and its spaces, before any [ ]
    var box: Int?             // the [ of a to-do
    var text: String

    private static let list = try! NSRegularExpression(pattern: #"^([ \t]*)([-*+]|\d{1,9}[.)])([ \t]+|$)((\[)[ xX]\](?:[ \t]+|$))?"#)
    private static let heading = try! NSRegularExpression(pattern: #"^ {0,3}#{1,6}(?:[ \t]+|$)"#)
    private static let quote = try! NSRegularExpression(pattern: #"^ {0,3}>[ \t]?"#)

    init(at off: Int, in source: NSString) {
        let full = source.lineRange(for: NSRange(location: min(off, source.length), length: 0))
        var r = full
        while r.length > 0, [0x0A, 0x0D].contains(source.character(at: r.upperBound - 1)) { r.length -= 1 }
        start = r.location
        end = r.upperBound
        text = source.substring(with: r)
        indent = text.prefix { $0 == " " || $0 == "\t" }.utf16.count
        content = start + indent
        let ns = text as NSString, all = NSRange(location: 0, length: ns.length)
        if let m = Self.list.firstMatch(in: text, range: all), !isThematicBreak {
            kind = .list
            marker = NSRange(location: start + m.range(at: 2).location, length: m.range(at: 2).length)
            markerEnd = start + m.range(at: 3).upperBound
            if m.range(at: 5).location != NSNotFound { box = start + m.range(at: 5).location }
            content = start + m.range.upperBound
        } else if let m = Self.heading.firstMatch(in: text, range: all) {
            kind = .heading
            content = start + m.range.upperBound
        } else if let m = Self.quote.firstMatch(in: text, range: all) {
            kind = .quote
            content = start + m.range.upperBound
        } else if text.trimmingCharacters(in: .whitespaces).hasPrefix("|") {
            kind = .table
        }
    }

    var isBlank: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }
    var isFence: Bool { let t = text.trimmingCharacters(in: .whitespaces); return t.hasPrefix("```") || t.hasPrefix("~~~") }
    private var isThematicBreak: Bool { text.range(of: #"^ {0,3}([-*_])( *\1){2,} *$"#, options: .regularExpression) != nil }

    /// A line whose block can't be joined to text: fences, tables, rules, HTML, images, display math.
    var isBlockSyntax: Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        return isFence || kind == .table || isThematicBreak || t.hasPrefix("<") || t.hasPrefix("![") || t.hasPrefix("$$")
    }
}
