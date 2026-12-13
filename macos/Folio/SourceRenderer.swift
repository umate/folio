import AppKit

/// Source mode (PRD §7): the raw Markdown in JetBrains Mono 14 / 1.65, syntax marks in accent, headings bold.
enum SourceRenderer {
    private static let marks: [Regex<AnyRegexOutput>] = [
        try! Regex(#"^#{1,6}(?= )"#),                // heading marks
        try! Regex(#"^\s*(?:[-*+]|\d+[.)])(?= )"#), // list markers
        try! Regex(#"^\s*(?:>\s?)+"#),              // quote marks
        try! Regex(#"\*\*|__|~~|==|`+|(?<![\w*])\*(?!\s)|(?<=\S)\*(?![\w*])"#), // inline marks
        try! Regex(#"\[[ xX]\]|\]\(|^\s*(?:---+|\*\*\*+|```.*)$|\[\^?|\]"#),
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
        let base: [NSAttributedString.Key: Any] = [.font: regular, .foregroundColor: pal.body, .paragraphStyle: ps,
                                                   .ligature: 0, .baselineOffset: (lh - (regular.ascender - regular.descender)) / 2]
        let out = NSMutableAttributedString(string: source, attributes: base)
        var starts: [Int] = []
        var inFence = false
        var location = 0
        let ns = source as NSString
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines, .substringNotRequired]) { _, lineRange, _, _ in
            starts.append(lineRange.location)
            let line = ns.substring(with: lineRange)
            location = lineRange.location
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
                for m in line.matches(of: regex) {
                    let r = NSRange(m.range, in: line)
                    out.addAttribute(.foregroundColor, value: pal.accent, range: NSRange(location: location + r.location, length: r.length))
                }
            }
        }
        if source.hasSuffix("\n") { starts.append(ns.length) }
        return (out, starts)
    }
}
