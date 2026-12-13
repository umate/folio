import XCTest
@testable import Folio

final class ReviewTests: XCTestCase {
    let doc = "# Field Notes\n\nMost of what we read arrives wrapped in interface.\n\n## On quiet\n\nOne document, one window.\n"

    private func mark(_ kind: Mark.Kind, _ quote: String, _ note: String) -> Mark {
        Mark(kind: kind, quote: quote, offset: (doc as NSString).range(of: quote).location, note: note)
    }

    /// PRD §14.7: removing the marks gives back the original document exactly.
    func testInlineExportRoundTrips() {
        let marks = [mark(.comment, "Most of what we read", "Too abstract."), mark(.edit, "On quiet", "On restraint")]
        let out = Review.export(source: doc, marks: marks, format: .inline, prompt: nil)
        XCTAssertTrue(out.contains("{==Most of what we read==}{>>Too abstract.<<}"))
        XCTAssertTrue(out.contains("## {~~On quiet~>On restraint~~}"))
        let stripped = out
            .replacing(/\{>>.*?<<\}/, with: "")
            .replacing(/\{==(.*?)==\}/) { String($0.1) }
            .replacing(/\{~~(.*?)~>.*?~~\}/) { String($0.1) }
        XCTAssertEqual(stripped, doc)
    }

    func testNotesAtEnd() {
        let out = Review.export(source: doc, marks: [mark(.comment, "One document", "Still true in split view?")], format: .notes, prompt: "Revise.")
        XCTAssertTrue(out.hasPrefix("Revise.\n\n# Field Notes"))
        XCTAssertTrue(out.contains("One document[1], one window."))
        XCTAssertTrue(out.hasSuffix("## Review notes\n\n1. Still true in split view?\n"))
    }

    func testReanchorsAfterEdit() {
        let m = mark(.comment, "One document", "x")
        let changed = "Intro line added.\n" + doc
        let r = Review.anchor(m, in: changed as NSString)
        XCTAssertEqual(r.map { (changed as NSString).substring(with: $0) }, "One document")
        XCTAssertNil(Review.anchor(m, in: "nothing here" as NSString))
    }

    func testStorePersists() throws {
        ReviewStore.directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = URL(fileURLWithPath: "/tmp/notes.md")
        let m = mark(.comment, "One document", "x")
        ReviewStore.save([m], for: file)
        XCTAssertEqual(ReviewStore.load(file), [m])
        ReviewStore.save([], for: file)
        XCTAssertEqual(ReviewStore.load(file), [])
    }

    /// Rendered text carries source offsets, so a selection maps back to exact source text.
    func testRenderedTextMapsToSource() {
        let src = "---\ntitle: x\n---\n# Title\n\nSome **bold** words and `code`.\n"
        let r = Renderer(palette: ThemeName.ink.palette(dark: false), zoom: 1, baseURL: nil).render(src, modified: nil)
        let text = r.text.string as NSString
        let ns = src as NSString
        for word in ["Some", "bold", "words", "code", "Title"] {
            let loc = text.range(of: word).location
            let off = Renderer.sourceOffset(r.text, at: loc)
            XCTAssertNotNil(off, word)
            XCTAssertEqual(ns.substring(with: NSRange(location: off!, length: (word as NSString).length)), word)
        }
    }
}
