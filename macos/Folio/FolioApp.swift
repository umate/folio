import SwiftUI
import UniformTypeIdentifiers

@main
struct FolioApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        DocumentGroup(viewing: MarkdownFile.self) { file in
            ReaderView(text: file.document.text, url: file.fileURL)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 760)
        .commands { FolioCommands() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.shared.applyAppearance()
    }
}

/// Opens .md, .markdown, .mdown and .txt (as Markdown). Read-only: the file is never written.
struct MarkdownFile: FileDocument {
    static let readableContentTypes: [UTType] = [UTType("net.daringfireball.markdown") ?? .plainText, .plainText]
    let text: String

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        text = String(decoding: data, as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        throw CocoaError(.fileWriteNoPermission)
    }
}

struct FolioCommands: Commands {
    @FocusedObject private var model: ReaderModel?
    @ObservedObject private var prefs = Prefs.shared

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Copy Changes") { model?.copyChanges() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(model?.marks.isEmpty ?? true)
        }
        CommandGroup(before: .toolbar) {
            Button(model?.mode == .source ? "Show Reading View" : "Show Source") { model?.toggleMode() }
                .keyboardShortcut("r")
                .disabled(model == nil)
            Divider()
            Picker("Appearance", selection: $prefs.appearance) {
                ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
            }
            Button("Switch Light / Dark") {
                prefs.toggleLightDark(currentlyDark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            Picker("Theme", selection: $prefs.theme) {
                ForEach(ThemeName.allCases) { Text($0.title).tag($0) }
            }
            Divider()
            Button("Actual Size") { prefs.zoom = 1 }.keyboardShortcut("0")
            Button("Zoom In") { prefs.zoomIn() }.keyboardShortcut("+")
            Button("Zoom Out") { prefs.zoomOut() }.keyboardShortcut("-")
            Divider()
        }
    }
}
