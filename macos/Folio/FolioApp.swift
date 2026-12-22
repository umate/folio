import Sparkle
import SwiftUI
import UniformTypeIdentifiers

@main
struct FolioApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    /// Sparkle: checks folio.artstudio.dev/appcast.xml (SUFeedURL) and installs signed updates.
    private let updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    var body: some Scene {
        DocumentGroup(viewing: MarkdownFile.self) { file in
            ReaderView(text: file.document.text, url: file.fileURL)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 760)
        .commands { FolioCommands(updater: updater.updater) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Prefs.shared.applyAppearance()
    }
}

/// Opens .md, .markdown, .mdown and .txt (as Markdown). Opened as a viewer: edits are written by the model (PRD §16).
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
    let updater: SPUUpdater
    @FocusedObject private var model: ReaderModel?
    @ObservedObject private var prefs = Prefs.shared

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { updater.checkForUpdates() }
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Copy Changes") { model?.copyChanges() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(model?.marks.isEmpty ?? true)
            Divider()
            Button(model?.editing == true ? "Done Editing" : "Edit Document") { model?.toggleEditing() }
                .keyboardShortcut("e")
                .disabled(model?.url == nil)
            Group {
                Button("Bold") { model?.wrap("**") }.keyboardShortcut("b")
                Button("Italic") { model?.wrap("*") }.keyboardShortcut("i")
                Button("To-Do") { model?.toggleTask() }.keyboardShortcut("t")
            }
            .disabled(model?.editing != true)
        }
        CommandGroup(before: .toolbar) {
            Picker("Appearance", selection: $prefs.appearance) {
                ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
            }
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
