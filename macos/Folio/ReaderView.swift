import SwiftUI

/// One document window: the page, the merged header row and the progress rail (PRD §5, §8).
struct ReaderView: View {
    @StateObject private var model: ReaderModel
    @ObservedObject private var prefs = Prefs.shared
    @Environment(\.colorScheme) private var scheme
    @State private var showAppearance = false

    init(text: String, url: URL?) {
        _model = StateObject(wrappedValue: ReaderModel(text: text, url: url))
    }

    private var pal: Palette { prefs.theme.palette(dark: scheme == .dark) }

    var body: some View {
        ZStack(alignment: .top) {
            PageView(model: model)
            review
            fades
            if !model.marks.isEmpty {
                ReviewStrip(model: model, pal: pal)
                    .padding(.trailing, 18) // the trash sits under the Aa button
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            if !model.rail.isEmpty {
                RailView(model: model, pal: pal)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 32)
                    .padding(.top, 190)
            }
            header
            if showAppearance {
                Color.black.opacity(0.001)
                    .onTapGesture { showAppearance = false }
                AppearancePanel(pal: pal, dark: scheme == .dark)
                    .padding(.top, 48)
                    .padding(.trailing, 18)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .onExitCommand { showAppearance = false }
            }
        }
        .ignoresSafeArea()
        .background(pal.page.ui)
        .background(WindowChrome())
        .frame(minWidth: 720, minHeight: 480)
        .focusedSceneObject(model)
        .onAppear(perform: refresh)
        .onChange(of: prefs.theme) { refresh() }
        .onChange(of: prefs.zoom) { refresh() }
        .onChange(of: prefs.width) { refresh() }
        .onChange(of: prefs.textSize) { refresh() }
        .onChange(of: scheme) { refresh() }
        .task { await watchFile() }
        .onDisappear { model.writeFile() }
    }

    private func refresh() {
        // Text size scales the text and the column by the same amount it then narrows: the page keeps its width.
        let t = prefs.textSize.scale
        model.apply(palette: pal, dark: scheme == .dark, theme: prefs.theme, zoom: prefs.zoom * t, width: prefs.width.points / t)
    }

    /// Live reload: re-render when the file changes on disk (editors often replace the file, so poll the date).
    private func watchFile() async {
        guard let url = model.url else { return }
        var last = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            let now = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            guard now != last, let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            last = now
            if text == model.onDisk { continue } // our own save
            model.setSource(text)
            refresh()
        }
    }

    /// Margin cards and the selection toolbar, scrolling with the page.
    private var review: some View {
        ZStack(alignment: .topLeading) {
            if !model.marks.isEmpty || model.composer != nil {
                MarginView(model: model, pal: pal)
                    .offset(x: model.marginX, y: -model.scrollTop)
            }
            if let box = model.selectionBox {
                SelectionToolbar(model: model)
                    .fixedSize()
                    .position(x: box.midX, y: box.minY - model.scrollTop - 26) // its 32 pt height, 10 pt above the line
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var fades: some View {
        VStack(spacing: 0) {
            pal.page.ui.frame(height: 52) // under the header row
            LinearGradient(colors: [pal.page.ui, pal.page.ui.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 24)
            Spacer()
            LinearGradient(colors: [pal.page.ui.opacity(0), pal.page.ui], startPoint: .top, endPoint: .bottom)
                .frame(height: 56)
        }
        .allowsHitTesting(false)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Spacer()
            if model.url != nil { ModeSwitch(pal: pal, editing: model.editing) { model.toggleEditing() } }
            AppearanceButton(pal: pal, active: showAppearance) { showAppearance.toggle() }
        }
        .overlay {
            Text(model.flash ?? model.fileName)
                .font(.inter(12))
                .foregroundStyle(pal.mute.ui)
                .lineLimit(1)
                .frame(maxWidth: 400)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 18)
        .frame(height: 52)
    }
}

/// View | Edit, with its shortcut shown so the way back is never a mystery (PRD §16).
struct ModeSwitch: View {
    let pal: Palette
    let editing: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text("⌘E").font(.inter(11)).foregroundStyle(pal.mute.ui)
            HStack(spacing: 0) {
                segment("View", on: !editing)
                segment("Edit", on: editing)
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 8).fill(pal.switchbg.ui))
            .fixedSize()
        }
        .help("Switch between reading and editing (⌘E)")
    }

    private func segment(_ title: String, on: Bool) -> some View {
        Text(title)
            .font(.inter(12, on ? 500 : 400))
            .foregroundStyle(on ? pal.ink.ui : pal.mute.ui)
            .padding(.horizontal, 12)
            .segment(on: on, pal: pal) { if !on { toggle() } }
    }
}

struct AppearanceButton: View {
    let pal: Palette
    let active: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "textformat.size")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(active ? pal.accent.ui : pal.ink.ui.opacity(0.75))
                .frame(width: 26, height: 26)
                .background(Circle().fill(hover || active ? pal.switchbg.ui : .clear))
        }
        .buttonStyle(.pressable)
        .onHover { hover = $0 }
        .help("Appearance and width")
    }
}
