import CryptoKit
import Foundation

/// A comment on, or a suggested edit to, a passage of the source file (PRD §11). Stored locally; the file is never changed.
struct Mark: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case comment, edit }

    var id = UUID()
    var kind: Kind
    var quote: String     // the exact source text the mark covers
    var offset: Int       // where the quote started (UTF-16), used to pick the right match when re-anchoring
    var note: String      // the comment, or the replacement text for an edit
    var created = Date()
}

enum ExportFormat: String, CaseIterable, Identifiable {
    case inline, notes
    var id: String { rawValue }
    var title: String { self == .inline ? "Inline marks" : "Notes at end" }
}

/// Reviews live in Application Support, one JSON file per document path.
enum ReviewStore {
    // FOLIO_REVIEWS lets UI tests keep their marks out of the real store.
    static var directory: URL = ProcessInfo.processInfo.environment["FOLIO_REVIEWS"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Folio/Reviews", isDirectory: true)

    private static func url(for file: URL) -> URL {
        let hash = SHA256.hash(data: Data(file.standardizedFileURL.path.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(hash.prefix(32)).json")
    }

    static func load(_ file: URL) -> [Mark] {
        guard let data = try? Data(contentsOf: url(for: file)) else { return [] }
        return (try? JSONDecoder().decode([Mark].self, from: data)) ?? []
    }

    static func save(_ marks: [Mark], for file: URL) {
        let target = url(for: file)
        if marks.isEmpty {
            try? FileManager.default.removeItem(at: target)
            return
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(marks).write(to: target, options: .atomic)
    }
}

enum Review {
    /// Finds the mark's quote in the (possibly changed) source: at its old offset, else the nearest match.
    static func anchor(_ mark: Mark, in source: NSString) -> NSRange? {
        let length = (mark.quote as NSString).length
        guard length > 0 else { return nil }
        if mark.offset + length <= source.length, source.substring(with: NSRange(location: mark.offset, length: length)) == mark.quote {
            return NSRange(location: mark.offset, length: length)
        }
        var best: NSRange?
        var search = NSRange(location: 0, length: source.length)
        while true {
            let r = source.range(of: mark.quote, options: [], range: search)
            guard r.location != NSNotFound else { break }
            if best == nil || abs(r.location - mark.offset) < abs(best!.location - mark.offset) { best = r }
            search = NSRange(location: r.location + 1, length: source.length - r.location - 1)
        }
        return best
    }

    /// Where a source range appears in rendered text, through the `.folioSrc` offsets the renderer tags runs with.
    static func renderedRange(of src: NSRange, in text: NSAttributedString) -> NSRange? {
        var lo = Int.max, hi = -1
        text.enumerateAttribute(.folioSrc, in: NSRange(location: 0, length: text.length)) { value, run, _ in
            guard let s = value as? Int else { return }
            let a = max(src.location, s), b = min(src.upperBound, s + run.length)
            if a < b { lo = min(lo, run.location + a - s); hi = max(hi, run.location + b - s) }
        }
        return hi > lo ? NSRange(location: lo, length: hi - lo) : nil
    }

    /// The source range a rendered selection came from: first to last character that maps back to the source.
    static func sourceRange(ofRendered r: NSRange, in text: NSAttributedString) -> NSRange? {
        var lo = Int.max, hi = -1
        text.enumerateAttribute(.folioSrc, in: r) { value, sub, _ in
            guard value != nil, let a = Renderer.sourceOffset(text, at: sub.location),
                  let b = Renderer.sourceOffset(text, at: sub.upperBound - 1) else { return }
            lo = min(lo, a); hi = max(hi, b + 1)
        }
        return hi > lo ? NSRange(location: lo, length: hi - lo) : nil
    }

    /// The document with the review inline, ready to paste into an LLM (PRD §11.5).
    /// Inline marks use CriticMarkup; notes-at-end numbers comments and lists them under `## Review notes`.
    static func export(source: String, marks: [Mark], format: ExportFormat, prompt: String?) -> String {
        let ns = source as NSString
        let anchored = marks.compactMap { m in anchor(m, in: ns).map { (m, $0) } }
            .sorted { $0.1.location < $1.1.location }
        var out = ""
        var cursor = 0
        var notes: [String] = []
        for (m, r) in anchored {
            if r.location < cursor {
                // Overlaps an earlier mark: keep the text once, attach the note after it.
                if m.kind == .comment {
                    if format == .inline { out += "{>>\(m.note)<<}" } else { notes.append(m.note); out += "[\(notes.count)]" }
                }
                continue
            }
            out += ns.substring(with: NSRange(location: cursor, length: r.location - cursor))
            let quote = ns.substring(with: r)
            switch (m.kind, format) {
            case (.comment, .inline): out += "{==\(quote)==}{>>\(m.note)<<}"
            case (.edit, .inline): out += "{~~\(quote)~>\(m.note)~~}"
            case (.comment, .notes):
                notes.append(m.note)
                out += "\(quote)[\(notes.count)]"
            case (.edit, .notes):
                notes.append("Change to: \(m.note)")
                out += "\(quote)[\(notes.count)]"
            }
            cursor = r.location + r.length
        }
        out += ns.substring(from: cursor)
        if format == .notes, !notes.isEmpty {
            if !out.hasSuffix("\n") { out += "\n" }
            out += "\n## Review notes\n\n" + notes.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n") + "\n"
        }
        if let prompt, !prompt.isEmpty { out = prompt + "\n\n" + out }
        return out
    }
}
