import XCTest

/// Drives the real app with real keys and mouse: find, comment, edit, cancel, copy, relaunch, ⌘R.
/// Screenshots go to /tmp/folio-snapshots/ui-*.png.
final class ReviewUITests: XCTestCase {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    var file: URL!
    var reviews: URL!
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("field-notes.md")
        try FileManager.default.copyItem(at: Self.repo.appendingPathComponent("docs/samples/field-notes.md"), to: file)
        reviews = dir.appendingPathComponent("reviews")
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: "/tmp/folio-snapshots"), withIntermediateDirectories: true)
    }

    override func tearDown() { app?.terminate() }

    private func launch() {
        app = XCUIApplication()
        app.launchArguments = [file.path]
        app.launchEnvironment["FOLIO_REVIEWS"] = reviews.path
        app.launch()
        XCTAssertTrue(page.waitForExistence(timeout: 10), "a window opens with the page")
    }

    private var page: XCUIElement { app.windows.firstMatch.textViews.firstMatch }

    /// Selects the first match the way a person can without a mouse: ⌘F, type, Return, Esc.
    private func find(_ text: String) {
        page.click()
        app.typeKey("f", modifierFlags: .command)
        app.typeText(text + "\r")
        app.typeKey(.escape, modifierFlags: [])
    }

    private func shot(_ name: String) throws {
        let png = app.windows.firstMatch.screenshot().pngRepresentation
        try png.write(to: URL(fileURLWithPath: "/tmp/folio-snapshots/ui-\(name).png"))
    }

    func testReviewFlow() throws {
        let original = try Data(contentsOf: file)
        launch()

        // Comment: select, C, type, ⌘↵.
        find("One document, one window.")
        XCTAssertTrue(app.buttons["Comment"].waitForExistence(timeout: 3), "toolbar over the selection")
        try shot("1-select")
        app.typeText("c")
        app.typeText("Does this still hold in split view?")
        try shot("2-compose")
        app.typeKey(.return, modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Does this still hold in split view?"].waitForExistence(timeout: 3), "card in the margin")
        XCTAssertTrue(app.staticTexts["1 comment"].exists, "header count")

        // Esc cancels a composer without saving.
        find("Type first, chrome last.")
        app.typeText("c")
        app.typeText("throwaway")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertFalse(app.staticTexts["throwaway"].waitForExistence(timeout: 1))
        XCTAssertTrue(app.staticTexts["1 comment"].exists)

        // Suggest edit: E opens prefilled with the selection.
        find("On quiet")
        app.typeText("e")
        app.typeKey("a", modifierFlags: .command)
        app.typeText("On restraint")
        app.typeKey(.return, modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["1 comment · 1 edit"].waitForExistence(timeout: 3))
        XCTAssertTrue((page.value as? String ?? "").contains("On restraint"), "edit shown inline")
        try shot("3-reviewing")

        // ⇧⌘C copies the document with CriticMarkup.
        NSPasteboard.general.clearContents()
        app.typeKey("c", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.staticTexts["Copied to clipboard"].waitForExistence(timeout: 3))
        try shot("4-copied")
        let copied = NSPasteboard.general.string(forType: .string) ?? ""
        XCTAssertTrue(copied.contains("{==One document, one window.==}{>>Does this still hold in split view?<<}"), copied)
        XCTAssertTrue(copied.contains("## {~~On quiet~>On restraint~~}"), copied)
        app.typeKey(.escape, modifierFlags: [])

        // ⌘R: Source mode has no review UI; back to Read restores it.
        page.click()
        app.typeKey("r", modifierFlags: .command)
        XCTAssertFalse(app.staticTexts["Does this still hold in split view?"].waitForExistence(timeout: 1))
        app.typeKey("r", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Does this still hold in split view?"].waitForExistence(timeout: 3))

        // Marks survive a relaunch; the file is untouched.
        app.terminate()
        launch()
        XCTAssertTrue(app.staticTexts["1 comment · 1 edit"].waitForExistence(timeout: 5), "marks persist")
        XCTAssertEqual(try Data(contentsOf: file), original, "the .md file is never written")
    }

    /// A real mouse drag across several lines, for checking the selection drawing by eye.
    func testDragSelection() throws {
        launch()
        let start = page.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(CGVector(dx: 520, dy: 470))
        let end = page.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(CGVector(dx: 700, dy: 700))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(app.buttons["Comment"].waitForExistence(timeout: 3), "toolbar after a drag")
        try shot("drag")
    }
}
