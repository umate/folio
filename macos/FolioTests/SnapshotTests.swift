import SwiftUI
import XCTest
@testable import Folio

/// Renders windows offscreen to /tmp/folio-snapshots for visual review against docs/screenshots.
/// No screen access needed. `<name>.png` is the window; `<name>-page.png` is the whole page, top to bottom.
@MainActor
final class SnapshotTests: XCTestCase {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let out = URL(fileURLWithPath: "/tmp/folio-snapshots")

    override func setUp() async throws {
        try FileManager.default.createDirectory(at: Self.out, withIntermediateDirectories: true)
        ReviewStore.directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) // not your real reviews
        Prefs.shared.theme = .ink
        Prefs.shared.zoom = 1
    }

    func testReference() async throws {
        let url = Self.repo.appendingPathComponent("docs/samples/markdown-reference.md")
        try await snapshot(url, "reference", appearance: .aqua)
        try await snapshot(url, "reference-dark", appearance: .darkAqua)
    }

    func testSource() async throws {
        let url = Self.repo.appendingPathComponent("docs/samples/markdown-reference.md")
        try await snapshot(url, "source", appearance: .aqua) { $0.mode = .source }
    }

    /// PRD §14.3: toggling Read/Source keeps the same passage on screen.
    func testToggleKeepsPassage() async throws {
        let url = Self.repo.appendingPathComponent("docs/samples/markdown-reference.md")
        try await snapshot(url, "source-tables", appearance: .aqua) { model in
            let i = model.rail.firstIndex { $0.isHeading && $0.title == "Tables" }!
            model.scroll(toRail: i)
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            model.toggleMode()
        }
        let text = try XCTUnwrap(lastPage?.string as NSString?)
        let clip = try XCTUnwrap(lastPage?.enclosingScrollView?.contentView)
        let lm = try XCTUnwrap(lastPage?.layoutManager)
        let glyph = lm.glyphIndex(for: NSPoint(x: 10, y: clip.bounds.minY + 120 - lastPage!.textContainerOrigin.y), in: lastPage!.textContainer!)
        let line = text.substring(with: text.lineRange(for: NSRange(location: lm.characterIndexForGlyph(at: glyph), length: 0)))
        XCTAssertTrue(line.hasPrefix("## Tables"), "top of Source view: \(line)")
    }

    /// A selection across lists and task items sits on the text, one band per line.
    func testSelection() async throws {
        let url = Self.repo.appendingPathComponent("docs/samples/markdown-reference.md")
        try await snapshot(url, "selection", appearance: .aqua) { model in
            let text = model.textView!.string as NSString
            let start = text.range(of: "Body copy is set").location
            let end = text.range(of: "Inline: bold, italic")
            model.textView!.setSelectedRange(NSRange(location: start, length: end.upperBound - start))
            model.textView!.scrollRangeToVisible(NSRange(location: start, length: 0))
        }
    }

    private var lastPage: PageTextView?

    private func snapshot(_ url: URL, _ name: String, appearance: NSAppearance.Name, size: NSSize = NSSize(width: 1200, height: 760),
                          configure: (ReaderModel) -> Void = { _ in }) async throws {
        let text = try String(contentsOf: url, encoding: .utf8)
        let host = NSHostingView(rootView: ReaderView(text: text, url: url))
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -5000, y: -5000), size: size),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.orderFrontRegardless()
        try await Task.sleep(for: .seconds(0.8))
        let page = try XCTUnwrap(Self.find(PageTextView.self, in: host))
        if let model = page.model {
            configure(model)
            try await Task.sleep(for: .seconds(0.5))
        }
        lastPage = page
        try Self.png(host, host.bounds, to: Self.out.appendingPathComponent("\(name).png"))
        try Self.png(page, page.bounds, to: Self.out.appendingPathComponent("\(name)-page.png"))
        window.close()
    }

    static func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        if let v = view as? T { return v }
        for s in view.subviews { if let v = find(type, in: s) { return v } }
        return nil
    }

    static func png(_ view: NSView, _ rect: NSRect, to url: URL) throws {
        view.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: rect))
        view.cacheDisplay(in: rect, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
    }
}
