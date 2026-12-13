import AppKit

/// Source mode (PRD §7): the raw Markdown in JetBrains Mono 14 / 1.65, syntax marks in accent, headings bold.
enum SourceRenderer {
    private static let marks: [NSRegularExpression] = [
        try! NSRegularExpression(pattern: #"^#{1,6}(?= )"#, options: .anchorsMatchLines),                // heading marks
        try! NSRegularExpression(pattern: #"^\s*(?:[-*+]|\d+[.)])(?= )"#, options: .anchorsMatchLines), // list markers
        try! NSRegularExpression(pattern: #"^\s*(?:>\s?)+"#, options: .anchorsMatchLines),              // quote marks
        try! NSRegularExpression(pattern: #"\*\*|__|~~|==|`+|(?<![\w*])\*(?!\s)|(?<=\S)\*(?![\w*])"#, options: .anchorsMatchLines), // inline marks
        try! NSRegularExpression(pattern: #"\[[ xX]\]|\]\(|^\s*(?:---+|\*\*\*+|```.*)$|\[\^?|\]"#, options: .anchorsMatchLines),
    ]

    /// Returns the text and the character offset where each line starts.
    static func render(_ source: String, palette pal: Palette, zoom z: CGFloat) -> (NSAttributedString, [Int]) {
        let size = 14 * z
        let lh = size * 1.65
        let regular = Fonts.mono(size)
        let bold = Fonts.mono(size, bold: true)
        let ps = NSMutableParagraphStyle()
        ps.minimumLineHeight = lh
        ps.maximumLineHeight = lh
        ps.lineBreakMode = .byWordWrapping
        let blank = NSMutableParagraphStyle()
        blank.minimumLineHeight = 8 * z
        blank.maximumLineHeight = 8 * z
        let base: [NSAttributedString.Key: Any] = [.font: regular, .foregroundColor: pal.body, .paragraphStyle: ps,
                                                   .ligature: 0, .baselineOffset: (lh - (regular.ascender - regular.descender)) / 2]
        let out = NSMutableAttributedString(string: source, attributes: base)
        var starts: [Int] = []
        var inFence = false
        var location = 0
        let ns = source as NSString
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines, .substringNotRequired]) { _, lineRange, enclosing, _ in
            starts.append(lineRange.location)
            let line = ns.substring(with: lineRange)
            location = lineRange.location
            // Blank lines are short, so paragraphs read as blocks (as in the mockup).
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                out.addAttribute(.paragraphStyle, value: blank, range: enclosing)
                return
            }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                inFence.toggle()
                out.addAttribute(.foregroundColor, value: pal.accent, range: lineRange)
                return
            }
            if inFence {
                out.addAttribute(.foregroundColor, value: pal.ink, range: lineRange)
                return
            }
            if line.hasPrefix("#") {
                out.addAttributes([.font: bold, .foregroundColor: pal.ink], range: lineRange)
            }
            for regex in marks {
                for m in regex.matches(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
                    out.addAttribute(.foregroundColor, value: pal.accent, range: NSRange(location: location + m.range.location, length: m.range.length))
                }
            }
        }
        if source.hasSuffix("\n") { starts.append(ns.length) }
        return (out, starts)
    }
}
