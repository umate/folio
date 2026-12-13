import SwiftUI
import XCTest
@testable import Folio

/// Review mode end to end, offscreen: select, comment, suggest an edit, copy. Snapshots go to /tmp/folio-snapshots.
@MainActor
final class ReviewFlowTests: XCTestCase {
    let url = SnapshotTests.repo.appendingPathComponent("docs/samples/field-notes.md")

    override func setUp() async throws {
        ReviewStore.directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        Prefs.shared.theme = .ink
        Prefs.shared.zoom = 1
        Prefs.shared.exportFormat = .inline
        Prefs.shared.includePrompt = true
        Prefs.shared.prompt = Prefs.defaultPrompt
    }

    func testCommentAndEdit() async throws {
        let original = try Data(contentsOf: url)
        let (window, host, page) = try await open()
        let model = try XCTUnwrap(page.model)

        try await select("Most of what we read on a screen arrives wrapped in interface:", in: page)
        XCTAssertNotNil(model.selectionBox, "toolbar shows for a selection")
        try snap(host, "review-1-select")

        model.startComposer(.comment)
        model.composer?.text = "Too abstract. Name two concrete examples of interface clutter"
        try await Task.sleep(for: .seconds(0.3))
        try snap(host, "review-2-compose")
        model.saveComposer()

        // Text after a badge still maps to its own source.
        try await select("toolbars, tabs", in: page)
        model.startComposer(.comment)
        XCTAssertEqual(model.composer?.quote, "toolbars, tabs")
        model.cancelComposer()
        // Marks don't overlap: no toolbar inside an existing highlight.
        try await select("arrives wrapped", in: page)
        XCTAssertNil(model.selectionBox)

        for (quote, note) in [("One document, one window.", "Does this still hold in split view? Say what happens with two files."),
                              ("“Software should get out of the way of the words.”", "Attribute this or cut it. It reads like a slogan.")] {
            try await select(quote, in: page)
            model.startComposer(.comment)
            model.composer?.text = note
            model.saveComposer()
        }
        try await select("On quiet", in: page)
        model.startComposer(.edit)
        XCTAssertEqual(model.composer?.text, "On quiet", "an edit starts with the selected text")
        model.composer?.text = "On restraint"
        model.saveComposer()
        try await Task.sleep(for: .seconds(0.4))
        try snap(host, "review-3-reviewing")

        XCTAssertEqual(model.summary, "3 comments · 1 edit")
        XCTAssertEqual(ReviewStore.load(url).count, 4, "marks persist")
        let out = model.exportText()
        XCTAssertTrue(out.hasPrefix(Prefs.defaultPrompt + "\n\n---"))
        XCTAssertTrue(out.contains("{==Most of what we read on a screen arrives wrapped in interface:==}{>>Too abstract."))
        XCTAssertTrue(out.contains("- {==One document, one window.==}{>>Does this"))
        XCTAssertTrue(out.contains("## {~~On quiet~>On restraint~~}"))
        XCTAssertEqual(model.markedSections.count, 3, "rail dots on the sections with marks")

        model.copyChanges()
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), out)
        try await Task.sleep(for: .seconds(0.3))
        try snap(host, "review-4-copied")

        let undo = UndoManager()
        model.clearReview(undo: undo)
        XCTAssertTrue(model.marks.isEmpty)
        undo.undo()
        XCTAssertEqual(model.marks.count, 4, "Clear review undoes")
        XCTAssertEqual(try Data(contentsOf: url), original, "the file is never written")
        window.close()
    }

    /// Marks reopen with the file.
    func testMarksReload() async throws {
        let quote = "One document, one window."
        let offset = (try String(contentsOf: url, encoding: .utf8) as NSString).range(of: quote).location
        ReviewStore.save([Mark(kind: .comment, quote: quote, offset: offset, note: "x")], for: url)
        let (window, _, page) = try await open()
        let model = try XCTUnwrap(page.model)
        XCTAssertEqual(model.marks.count, 1)
        XCTAssertNotNil(model.markY.values.first)
        window.close()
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
        return (window, host, try XCTUnwrap(SnapshotTests.find(PageTextView.self, in: host)))
    }

    private func select(_ s: String, in page: PageTextView) async throws {
        let r = (page.string as NSString).range(of: s)
        XCTAssertNotEqual(r.location, NSNotFound, s)
        page.setSelectedRange(r)
        try await Task.sleep(for: .seconds(0.2))
    }

    private func snap(_ host: NSView, _ name: String) throws {
        try SnapshotTests.png(host, host.bounds, to: SnapshotTests.out.appendingPathComponent("\(name).png"))
    }
}
