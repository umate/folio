import XCTest
@testable import Folio

final class RendererTests: XCTestCase {
    func testFrontMatterIsHiddenAndFeedsMeta() {
        let r = Renderer(palette: ThemeName.ink.palette(dark: false), zoom: 1, baseURL: nil)
            .render("---\ndate: 2026-12-13\ntags: [a, b]\n---\n# Title\n\nBody.\n", modified: nil)
        XCTAssertTrue(r.text.string.hasPrefix("December 13, 2026"))
        XCTAssertFalse(r.text.string.contains("tags:"))
        XCTAssertEqual(r.rail.map(\.title), ["Title", "Title"])
        XCTAssertEqual(r.rail.map(\.sourceLine), [5, 7])
    }

    func testOrdinals() {
        XCTAssertEqual(Renderer.ordinal(2, depth: 1), "b")
        XCTAssertEqual(Renderer.ordinal(4, depth: 2), "iv")
    }
}

final class MathTests: XCTestCase {
    func testInlineMathRenders() throws {
        let r = try XCTUnwrap(MathRender.image("E = mc^2", size: 17, color: .black, display: false))
        XCTAssertGreaterThan(r.image.size.width, 20)
        XCTAssertGreaterThan(r.descent, 0)
    }

    func testPreprocessKeepsLinesAndConvertsMath() {
        let (out, notes) = Renderer.preprocess("a $x^2$ b\n$$\n\\int\n$$\n[^1]: note\n`$HOME`")
        XCTAssertEqual(out, "a `$x^2$` b\n```math\n\\int\n```\n\n`$HOME`")
        XCTAssertEqual(notes, ["1": "note"])
    }
}
