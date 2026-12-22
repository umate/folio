import SwiftUI
import XCTest
@testable import Folio

/// In-place editing on the source (PRD §16): each case renders Markdown, edits at a rendered position, checks the source.
final class EditorTests: XCTestCase {
    private func render(_ s: String) -> NSAttributedString {
        Renderer(palette: ThemeName.ink.palette(dark: false), zoom: 1, baseURL: nil).render(s, modified: nil).text
    }

    /// Rendered caret just after `needle` (or before it with `before`).
    private func at(_ needle: String, in text: NSAttributedString, before: Bool = false) -> Int {
        let r = (text.string as NSString).range(of: needle)
        XCTAssertNotEqual(r.location, NSNotFound, needle)
        return before ? r.location : r.upperBound
    }

    private func type(_ s: String, after needle: String, in src: String) -> String? {
        let text = render(src)
        return Editor.replace(NSRange(location: at(needle, in: text), length: 0), with: s, in: text, source: src as NSString)?.source
    }

    private func caret(after needle: String, in src: String) -> Int? {
        let text = render(src)
        return Editor.sourceCaret(at(needle, in: text), in: text, source: src as NSString)
    }

    func testTypingGoesIntoTheSource() {
        XCTAssertEqual(type(",", after: "Hello", in: "# T\n\nHello world.\n"), "# T\n\nHello, world.\n")
        XCTAssertEqual(type("s", after: "bold", in: "a **bold** b\n"), "a **bolds** b\n", "typing at the end of bold stays bold")
        XCTAssertEqual(type("!", after: "link", in: "a [link](http://x.y) b\n"), "a [link!](http://x.y) b\n")
        XCTAssertEqual(type("x", after: "one", in: "- one\n- two\n"), "- onex\n- two\n")
        XCTAssertEqual(type("y", after: "let a", in: "```swift\nlet a = 1\n```\n"), "```swift\nlet ay = 1\n```\n")
        XCTAssertEqual(type("Z", after: "HEADING", in: "#### Heading\n"), "#### HeadingZ\n", "uppercased H4 still maps")
    }

    func testSelectionKeepsMarkdownAround() {
        let src = "a **bold** text\n"
        let text = render(src)
        let r = (text.string as NSString).range(of: "bold")
        XCTAssertEqual(Editor.replace(r, with: "new", in: text, source: src as NSString)?.source, "a **new** text\n")
        let across = (text.string as NSString).range(of: "ld te")
        XCTAssertEqual(Editor.replace(across, with: "", in: text, source: src as NSString)?.source, "a **bo**xt\n")
        // Across paragraphs everything between goes, joining them.
        let two = "One two.\n\nThree four.\n"
        let t2 = render(two)
        let r2 = NSRange(location: at("One ", in: t2), length: at("Three", in: t2) - at("One ", in: t2))
        XCTAssertEqual(Editor.replace(r2, with: "", in: t2, source: two as NSString)?.source, "One  four.\n")
    }

    func testReturn() {
        func ret(_ src: String, after needle: String) -> Change? {
            guard let off = caret(after: needle, in: src) else { return nil }
            return Editor.newline(at: off, in: src as NSString)
        }
        XCTAssertEqual(ret("abcd\n", after: "ab")?.source, "ab\n\ncd\n")
        XCTAssertEqual(ret("- apple\n", after: "apple")?.source, "- apple\n- \n")
        XCTAssertEqual(ret("1. apple\n", after: "apple")?.source, "1. apple\n2. \n")
        XCTAssertEqual(ret("- [ ] apple\n", after: "apple")?.source, "- [ ] apple\n- [ ] \n")
        XCTAssertEqual(ret("> quoted\n", after: "quo")?.source, "> quo\n>\n> ted\n")
        XCTAssertEqual(ret("```\nxy\n```\n", after: "x")?.source, "```\nx\ny\n```\n")
        // The new item is a place the caret can go.
        let item = ret("- apple\n", after: "apple")!
        XCTAssertNotNil(Editor.renderedCaret(item.caret, in: render(item.source)))
        // Return on an empty item leaves the list; typing then starts a paragraph, not more of the item.
        let off = Editor.renderedCaret(item.caret, in: render(item.source))!
        let empty = Editor.sourceCaret(off, in: render(item.source), source: item.source as NSString)!
        let out = Editor.newline(at: empty, in: item.source as NSString)!
        XCTAssertEqual(out.source, "- apple\n\n\n")
        XCTAssertEqual(Editor.apply([(NSRange(location: out.caret, length: 0), "x")], to: out.source as NSString, caret: out.caret).source, "- apple\n\nx\n")
        // A nested empty item moves out a level first.
        XCTAssertEqual(Editor.newline(at: 8, in: "- a\n  - \n" as NSString)?.source, "- a\n- \n")
    }

    func testReturnKeepsMarkupWithItsText() {
        // The closing * of an italic paragraph stays on its line, so it doesn't become a stray list marker.
        XCTAssertEqual(Editor.newline(at: 4, in: "*ab.*\n\nNext" as NSString)?.source, "*ab.*\n\n\n\nNext")
        XCTAssertEqual(Editor.newline(at: 5, in: "[link](http://x)\n" as NSString)?.source, "[link](http://x)\n\n\n")
    }

    func testReturnAtTheStartOfABlockMakesAnEmptyParagraphAbove() {
        let c = Editor.newline(at: 3, in: "a\n\nbcd")!
        XCTAssertEqual(c.source, "a\n\n\n\nbcd")
        XCTAssertEqual(c.caret, 5, "the caret stays with the text")
        XCTAssertEqual(c.empty, 3)
        XCTAssertEqual(Editor.newline(at: 4, in: "a\n\n*bc*")?.empty, 3, "after an opening *")
        // Backspace in the second of two empty paragraphs removes just that one.
        XCTAssertEqual(Editor.joinBackward(at: 8, in: "prev\n\n\n\n\n\npara")?.source, "prev\n\n\n\npara")
    }

    func testAutoListsRenderWithACaretPlace() {
        for src in ["a\n\n- ", "a\n\n1. ", "a\n\n-", "a\n\n- [ ] "] {
            let text = render(src)
            XCTAssertNotNil(Editor.renderedCaret((src as NSString).length, in: text), src)
        }
        XCTAssertTrue(render("a\n\n- [ ] ").string.contains("\u{FFFC}"), "an empty to-do shows its checkbox")
    }

    func testTabNestsAndUnnests() {
        let src = "- a\n- b\n" as NSString
        let nested = Editor.indent(at: 6, out: false, in: src)!
        XCTAssertEqual(nested.source, "- a\n  - b\n")
        XCTAssertEqual(nested.caret, 8)
        XCTAssertEqual(Editor.indent(at: nested.caret, out: true, in: nested.source as NSString)?.source, "- a\n- b\n")
        XCTAssertNil(Editor.indent(at: 2, out: false, in: src), "the first item has nothing to nest under")
        XCTAssertEqual(Editor.indent(at: 9, out: false, in: "1. a\n2. b\n")?.source, "1. a\n   1. b\n")
    }

    func testTasks() {
        XCTAssertEqual(Editor.toggleTask(from: 2, to: 2, in: "Buy milk\n")?.source, "- [ ] Buy milk\n")
        XCTAssertEqual(Editor.toggleTask(from: 2, to: 2, in: "- a\n")?.source, "- [ ] a\n")
        XCTAssertEqual(Editor.toggleTask(from: 6, to: 6, in: "- [ ] a\n")?.source, "- a\n")
        XCTAssertEqual(Editor.toggleTask(from: 0, to: 4, in: "a\nb\n")?.source, "- [ ] a\n- [ ] b\n")
        XCTAssertEqual(Editor.toggleTask(from: 3, to: 3, in: "a\n\n")?.source, "a\n\n- [ ] ", "on an empty line")
        XCTAssertEqual(Editor.toggleCheckbox(at: 2, in: "- [ ] a")?.source, "- [x] a")
        XCTAssertEqual(Editor.toggleCheckbox(at: 2, in: "- [x] a")?.source, "- [ ] a")
        // The rendered checkbox carries its [ offset.
        let text = render("- [ ] a\n")
        let i = (text.string as NSString).range(of: "\u{FFFC}").location
        XCTAssertEqual(text.attribute(.folioTask, at: i, effectiveRange: nil) as? Int, 2)
    }

    func testBackspaceAndDeleteAtBlockEdges() {
        XCTAssertEqual(Editor.joinBackward(at: 3, in: "a\n\nb")?.source, "ab")
        XCTAssertEqual(Editor.joinBackward(at: 3, in: "## H")?.source, "H", "a heading becomes a paragraph")
        XCTAssertEqual(Editor.joinBackward(at: 6, in: "- a\n- b")?.source, "- a\n\nb", "an item becomes a paragraph after the list")
        XCTAssertNil(Editor.joinBackward(at: 8, in: "```\nx\n```\n\nb"), "never into a code fence")
        XCTAssertEqual(Editor.joinForward(at: 1, in: "a\n\nb")?.source, "ab")
        XCTAssertEqual(Editor.joinForward(at: 3, in: "- a\n- b")?.source, "- ab")
    }

    func testBoldAndItalic() {
        let src = "a word b" as NSString
        let bold = Editor.wrap(NSRange(location: 2, length: 4), marker: "**", in: src)!
        XCTAssertEqual(bold.source, "a **word** b")
        XCTAssertEqual(bold.caret, 4)
        XCTAssertEqual(bold.length, 4)
        XCTAssertEqual(Editor.wrap(NSRange(location: 4, length: 4), marker: "**", in: bold.source as NSString)?.source, "a word b")
        XCTAssertEqual(Editor.wrap(NSRange(location: 2, length: 4), marker: "*", in: src)?.source, "a *word* b")
        XCTAssertEqual(Editor.wrap(NSRange(location: 4, length: 4), marker: "*", in: "a **word** b")?.source, "a ***word*** b", "italic inside bold")
    }

    /// A run whose rendered text doesn't match the source is never edited, rather than edited in the wrong place.
    func testMismatchedTextIsLocked() {
        let src = "Fish &amp; chips\n"
        let text = render(src)
        if let out = Editor.replace(NSRange(location: at("chips", in: text), length: 0), with: "!", in: text, source: src as NSString) {
            XCTAssertEqual(out.source, "Fish &amp; chips!\n")
        }
    }
}

/// Editing end to end in a window, on a copy of the sample: typing, Return, lists, undo, saving.
@MainActor
final class EditingFlowTests: XCTestCase {
    var url: URL!

    override func setUp() async throws {
        ReviewStore.directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        Prefs.shared.theme = .ink
        Prefs.shared.textSize = .normal
        Prefs.shared.zoom = 1
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("notes.md")
        try "# Notes\n\nA quiet page does the opposite.\n\n## List\n\n- one\n- two\n".write(to: url, atomically: true, encoding: .utf8)
    }

    func testEditInPlace() async throws {
        let (window, host, page) = try await open()
        let model = try XCTUnwrap(page.model)
        XCTAssertFalse(page.isEditable)
        model.toggleEditing()
        XCTAssertTrue(page.isEditable)

        // Typing in a paragraph.
        caret(after: "A quiet", in: page)
        page.insertText(",", replacementRange: NSRange(location: NSNotFound, length: 0))
        page.insertText(" calm", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(model.source.contains("A quiet, calm page"))
        XCTAssertTrue(page.string.contains("A quiet, calm page"))
        XCTAssertEqual(page.selectedRange().location, (page.string as NSString).range(of: "A quiet, calm").upperBound, "the caret follows the typing")

        // C types a c while editing; it doesn't open a comment.
        page.setSelectedRange((page.string as NSString).range(of: "calm"))
        page.keyDown(with: try key("c"))
        XCTAssertNil(model.composer)
        XCTAssertTrue(model.source.contains("A quiet, c page"))

        // Return at the end of a paragraph, then typing, makes a new paragraph.
        caret(after: "opposite.", in: page)
        page.insertNewline(nil)
        XCTAssertNotNil(page.string.range(of: "opposite.\n\n"), "an empty paragraph holds the caret")
        page.insertText("New paragraph.", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(model.source.contains("opposite.\n\nNew paragraph.\n\n## List"))

        // Lists: Return continues, Tab nests, ⌘T makes a to-do, Return on an empty item leaves the list.
        caret(after: "two", in: page)
        page.insertNewline(nil)
        page.insertText("three", replacementRange: NSRange(location: NSNotFound, length: 0))
        page.insertTab(nil)
        XCTAssertTrue(model.source.hasSuffix("- two\n  - three\n"), model.source.debugDescription)
        model.toggleTask()
        XCTAssertTrue(model.source.hasSuffix("- two\n  - [ ] three\n"), model.source.debugDescription)
        page.insertNewline(nil)
        page.insertNewline(nil)
        page.insertNewline(nil)
        page.insertText("After.", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(model.source.hasSuffix("  - [ ] three\n\nAfter.\n"), model.source.debugDescription)
        // "- " starts a list.
        page.insertNewline(nil)
        page.insertText("-", replacementRange: NSRange(location: NSNotFound, length: 0))
        page.insertText(" ", replacementRange: NSRange(location: NSNotFound, length: 0))
        page.insertText("dash", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(model.source.hasSuffix("After.\n\n- dash\n"), model.source.debugDescription)
        try await Task.sleep(for: .seconds(0.3))
        try snap(host, "edit-1-typed")

        // Backspace at the start of an item makes it a paragraph.
        caret(before: "dash", in: page)
        page.deleteBackward(nil)
        XCTAssertTrue(model.source.hasSuffix("After.\n\ndash\n"), model.source.debugDescription)

        // Clicking a checkbox ticks it.
        let box = (page.string as NSString).range(of: "\u{FFFC}").location
        let bracket = try XCTUnwrap(page.textStorage?.attribute(.folioTask, at: box, effectiveRange: nil) as? Int)
        model.toggleCheckbox(at: bracket)
        XCTAssertTrue(model.source.contains("- [x] three"))

        // Saved shortly after; undo steps back through the edits.
        try await Task.sleep(for: .seconds(0.8))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), model.source)
        let edited = model.source
        model.editUndo.undo()
        XCTAssertTrue(model.source.contains("- [ ] three"))
        model.editUndo.redo()
        XCTAssertEqual(model.source, edited)
        while model.editUndo.canUndo { model.editUndo.undo() }
        XCTAssertEqual(model.source, "# Notes\n\nA quiet page does the opposite.\n\n## List\n\n- one\n- two\n")

        model.toggleEditing()
        XCTAssertFalse(page.isEditable)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), model.source, "leaving edit mode saves")
        try snap(host, "edit-2-done")
        window.close()
    }

    /// Your reports: Return after an italic paragraph, then "- a"; Return at the start of a paragraph shows an empty one.
    func testReturnAtParagraphEdges() async throws {
        try "# Notes\n\n*An italic lede.*\n\nBody text.\n".write(to: url, atomically: true, encoding: .utf8)
        let (window, host, page) = try await open()
        let model = try XCTUnwrap(page.model)
        model.toggleEditing()
        caret(after: "lede.", in: page)
        page.insertNewline(nil)
        for s in ["-", " ", "a"] { page.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        XCTAssertEqual(model.source, "# Notes\n\n*An italic lede.*\n\n- a\n\nBody text.\n")

        caret(before: "Body", in: page)
        page.insertNewline(nil)
        XCTAssertNotNil(page.string.range(of: "\n\nBody"), "an empty paragraph shows above")
        XCTAssertEqual(page.selectedRange().location, (page.string as NSString).range(of: "Body").location, "the caret stays on the text")
        page.insertNewline(nil)
        XCTAssertNotNil(page.string.range(of: "\n\n\nBody"), "and another")
        // Typing in the empty paragraph above fills it.
        page.setSelectedRange(NSRange(location: (page.string as NSString).range(of: "Body").location - 1, length: 0))
        page.insertText("Above.", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(model.source.contains("- a\n\n\n\nAbove.\n\nBody text."), model.source.debugDescription)
        XCTAssertNotNil(page.string.range(of: "\n\nAbove.\nBody"), "one empty paragraph is left above it")
        try snap(host, "edit-3-empty-paragraphs")
        window.close()
    }

    func testReadModeNeverWrites() async throws {
        let (window, _, page) = try await open()
        let before = try Data(contentsOf: url)
        caret(after: "A quiet", in: page)
        page.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        page.insertNewline(nil)
        page.insertTab(nil)
        page.deleteBackward(nil)
        page.deleteForward(nil)
        XCTAssertEqual(page.model?.source, String(decoding: before, as: UTF8.self))
        try await Task.sleep(for: .seconds(0.7))
        XCTAssertEqual(try Data(contentsOf: url), before)
        window.close()
    }

    private func caret(after s: String, in page: PageTextView) {
        let r = (page.string as NSString).range(of: s)
        XCTAssertNotEqual(r.location, NSNotFound, s)
        page.setSelectedRange(NSRange(location: r.upperBound, length: 0))
    }

    private func caret(before s: String, in page: PageTextView) {
        page.setSelectedRange(NSRange(location: (page.string as NSString).range(of: s).location, length: 0))
    }

    private func key(_ c: String) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                       characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: 8))
    }

    private func open() async throws -> (NSWindow, NSView, PageTextView) {
        let text = try String(contentsOf: url, encoding: .utf8)
        let host = NSHostingView(rootView: ReaderView(text: text, url: url))
        let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 1160, height: 740),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        try await Task.sleep(for: .seconds(0.8))
        let page = try XCTUnwrap(SnapshotTests.find(PageTextView.self, in: host))
        window.makeFirstResponder(page)
        return (window, host, page)
    }

    private func snap(_ host: NSView, _ name: String) throws {
        try SnapshotTests.png(host, host.bounds, to: SnapshotTests.out.appendingPathComponent("\(name).png"))
    }
}
