import AppKit

/// Light syntax colouring for code blocks: keywords in accent, strings in `str`, comments muted.
/// Line-based and language-agnostic on purpose; it only has to look right, not parse.
enum Highlighter {
    private static let keywords: Set<String> = [
        // Swift, JS/TS, Python, Go, Rust, shell: the common ones
        "import", "struct", "class", "enum", "func", "let", "var", "return", "if", "else", "for", "while", "in", "guard",
        "switch", "case", "default", "break", "continue", "protocol", "extension", "some", "any", "self", "Self", "init",
        "static", "private", "public", "internal", "final", "override", "throws", "try", "await", "async", "nil", "true",
        "false", "const", "function", "export", "from", "new", "this", "null", "undefined", "typeof", "interface", "type",
        "def", "None", "True", "False", "elif", "lambda", "with", "as", "pass", "yield", "package", "fn", "pub", "mut",
        "impl", "use", "mod", "match", "echo", "then", "fi", "do", "done", "SELECT", "FROM", "WHERE", "select", "from", "where",
    ]

    private static let token = /(\/\/.*|--\s.*|"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|`[^`]*`|\b[A-Za-z_][A-Za-z0-9_]*\b)/
    private static let hashToken = /(#.*|"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|`[^`]*`|\b[A-Za-z_][A-Za-z0-9_]*\b)/

    static func highlight(_ line: String, language: String?, base: [NSAttributedString.Key: Any], pal: Palette) -> NSAttributedString {
        let out = NSMutableAttributedString(string: line, attributes: base)
        let hashComments = ["python", "py", "sh", "bash", "zsh", "shell", "ruby", "rb", "yaml", "yml", "toml"].contains(language?.lowercased() ?? "")
        let ns = line as NSString
        for m in line.matches(of: hashComments ? hashToken : token) {
            let s = String(m.output.0)
            let r = NSRange(m.range, in: line)
            if s.hasPrefix("//") || s.hasPrefix("#") || s.hasPrefix("-- ") {
                out.addAttribute(.foregroundColor, value: pal.mute, range: NSRange(location: r.location, length: ns.length - r.location))
                break
            } else if s.hasPrefix("\"") || s.hasPrefix("'") || s.hasPrefix("`") {
                out.addAttribute(.foregroundColor, value: pal.str, range: r)
            } else if keywords.contains(s) {
                out.addAttribute(.foregroundColor, value: pal.accent, range: r)
            }
        }
        return out
    }
}
