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
            if !model.rail.isEmpty {
                RailView(model: model, pal: pal)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 32)
                    .padding(.top, 190)
            }
            header
            if model.showCopyPanel {
                Color.black.opacity(0.001)
                    .onTapGesture { model.showCopyPanel = false }
                CopyPanel(model: model, pal: pal)
                    .padding(.top, 48)
                    .padding(.trailing, 18)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .onExitCommand { model.showCopyPanel = false }
            }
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
        .onChange(of: scheme) { refresh() }
        .onChange(of: model.mode) { refresh() }
        .task { await watchFile() }
    }

    private func refresh() {
        model.apply(palette: pal, dark: scheme == .dark, theme: prefs.theme, zoom: prefs.zoom)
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
            model.setSource(text)
            refresh()
        }
    }

    /// Margin cards and the selection toolbar, scrolling with the page.
    private var review: some View {
        ZStack(alignment: .topLeading) {
            if model.mode == .read, !model.marks.isEmpty || model.composer != nil {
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
            LinearGradient(colors: [pal.page.ui, pal.page.ui.opacity(0.92), pal.page.ui.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 76)
            Spacer()
            LinearGradient(colors: [pal.page.ui.opacity(0), pal.page.ui], startPoint: .top, endPoint: .bottom)
                .frame(height: 56)
        }
        .allowsHitTesting(false)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Spacer()
            if model.marks.isEmpty {
                Text("⌘R")
                    .font(.inter(10))
                    .foregroundStyle(pal.mute.ui)
            } else {
                ReviewSummary(model: model, pal: pal)
            }
            ModeSwitch(mode: $model.mode, pal: pal)
            AppearanceButton(pal: pal, dark: scheme == .dark, active: showAppearance) { showAppearance.toggle() }
        }
        .overlay {
            Text(model.copiedCode ? "Code copied" : model.fileName)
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

/// Read | Source segmented switch.
struct ModeSwitch: View {
    @Binding var mode: Mode
    let pal: Palette

    var body: some View {
        HStack(spacing: 0) {
            segment("Read", .read)
            segment("Source", .source)
        }
        .padding(2)
        .background(Capsule().fill(pal.switchbg.ui))
    }

    private func segment(_ title: String, _ value: Mode) -> some View {
        let on = mode == value
        return Text(title)
            .font(.inter(11, on ? 500 : 400))
            .foregroundStyle(on ? pal.ink.ui : pal.mute.ui)
            .padding(.horizontal, 11)
            .frame(height: 20)
            .background {
                if on {
                    Capsule().fill(pal.seg.ui).shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
                }
            }
            .contentShape(Capsule())
            .onTapGesture { withAnimation(.easeOut(duration: 0.12)) { mode = value } }
    }
}

struct AppearanceButton: View {
    let pal: Palette
    let dark: Bool
    let active: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: dark ? "moon" : "sun.max")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(active ? pal.accent.ui : pal.ink.ui.opacity(0.75))
                .frame(width: 26, height: 26)
                .background(Circle().fill(hover || active ? pal.switchbg.ui : .clear))
                .overlay(Circle().strokeBorder(active ? pal.accent.ui : pal.faint.ui, lineWidth: active ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Appearance")
    }
}
