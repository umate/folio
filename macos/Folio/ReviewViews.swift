import SwiftUI

/// Floating dark toolbar above a selection: Comment `C`, Suggest edit `E` (PRD §11.1).
struct SelectionToolbar: View {
    @ObservedObject var model: ReaderModel

    var body: some View {
        HStack(spacing: 2) {
            item("text.bubble", "Comment", "C") { model.startComposer(.comment) }
            item("pencil", "Suggest edit", "E") { model.startComposer(.edit) }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.11)))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .environment(\.colorScheme, .dark)
    }

    private func item(_ icon: String, _ title: String, _ key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 11))
                Text(title).font(.inter(12, 500))
                Text(key).font(.inter(10)).foregroundStyle(.white.opacity(0.45))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverFill())
    }
}

private struct HoverFill: ButtonStyle {
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(hover || configuration.isPressed ? 0.12 : 0)))
            .onHover { hover = $0 }
    }
}

/// The right margin: one card per comment, aligned with its highlight and never overlapping, plus the composer.
struct MarginView: View {
    @ObservedObject var model: ReaderModel
    let pal: Palette

    var body: some View {
        MarginStack {
            ForEach(model.unanchored) { m in
                UnanchoredCard(mark: m, pal: pal) { model.delete(m.id) }
                    .layoutValue(key: DesiredY.self, value: ReaderModel.topInset)
            }
            ForEach(model.marks.filter { $0.kind == .comment && $0.id != model.composer?.id }) { m in
                if let y = model.markY[m.id] {
                    CommentCard(mark: m, number: model.number(of: m.id, offset: m.offset), pal: pal, model: model)
                        .layoutValue(key: DesiredY.self, value: y - 10)
                }
            }
            if let c = model.composer {
                ComposerCard(model: model, c: c, pal: pal, number: c.kind == .comment ? model.number(of: c.id, offset: c.offset) : nil)
                    .layoutValue(key: DesiredY.self, value: c.y - 10)
            }
        }
        .frame(width: MarginStack.width)
    }
}

private struct DesiredY: LayoutValueKey {
    static let defaultValue: CGFloat = 0
}

/// Places each card at its wanted y, pushed down just enough to clear the card above.
struct MarginStack: Layout {
    static let width: CGFloat = 290

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: Self.width, height: 1)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var bottom = -CGFloat.infinity
        for v in subviews.sorted(by: { $0[DesiredY.self] < $1[DesiredY.self] }) {
            let size = v.sizeThatFits(ProposedViewSize(width: Self.width, height: nil))
            let y = max(v[DesiredY.self], bottom + 12)
            v.place(at: CGPoint(x: bounds.minX, y: bounds.minY + y), proposal: ProposedViewSize(width: Self.width, height: size.height))
            bottom = y + size.height
        }
    }
}

private struct Badge: View {
    let number: Int
    let pal: Palette
    var body: some View {
        Text("\(number)")
            .font(.inter(9, 600))
            .foregroundStyle(pal.page.ui)
            .frame(width: 15, height: 15)
            .background(Circle().fill(pal.accent.ui))
    }
}

private func card<V: View>(_ pal: Palette, stroke: Color? = nil, @ViewBuilder _ content: () -> V) -> some View {
    VStack(alignment: .leading, spacing: 8, content: content)
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .frame(width: MarginStack.width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(pal.page.ui))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(stroke ?? pal.line.ui, lineWidth: stroke == nil ? 1 : 1.25))
        .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
}

struct CommentCard: View {
    let mark: Mark
    let number: Int
    let pal: Palette
    @ObservedObject var model: ReaderModel
    @State private var hover = false

    var body: some View {
        card(pal, stroke: hover ? pal.accent.ui.opacity(0.6) : nil) {
            HStack(spacing: 7) {
                Badge(number: number, pal: pal)
                Text("You · \(when)").font(.inter(11)).foregroundStyle(pal.mute.ui)
                Spacer()
                if hover {
                    small("Edit") { model.open(mark.id) }
                    small("Delete") { model.delete(mark.id) }
                }
            }
            Text(mark.note)
                .font(.inter(12.5))
                .foregroundStyle(pal.ink.ui)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .contentShape(Rectangle())
        .onTapGesture { model.scroll(toMark: mark.id) }
        .onHover { hover = $0; model.hovered = $0 ? mark.id : (model.hovered == mark.id ? nil : model.hovered) }
    }

    private var when: String {
        Date().timeIntervalSince(mark.created) < 60 ? "just now" : Self.relative.localizedString(for: mark.created, relativeTo: Date())
    }
    private static let relative = RelativeDateTimeFormatter()

    private func small(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.plain).font(.inter(11)).foregroundStyle(pal.mute.ui)
    }
}

/// A mark whose text is no longer in the file (PRD §11.6).
struct UnanchoredCard: View {
    let mark: Mark
    let pal: Palette
    let delete: () -> Void

    var body: some View {
        card(pal) {
            HStack {
                Text("Not found in the file").font(.inter(11, 500)).foregroundStyle(pal.mute.ui)
                Spacer()
                Button("Delete", action: delete).buttonStyle(.plain).font(.inter(11)).foregroundStyle(pal.mute.ui)
            }
            Text("“\(mark.quote)”").font(.newsreader(12.5, italic: true)).foregroundStyle(pal.mute.ui).lineLimit(2)
            Text(mark.note).font(.inter(12.5)).foregroundStyle(pal.ink.ui).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Writes a comment or a suggested edit: Esc cancels, ⌘↵ saves (PRD §11.2, §11.3).
struct ComposerCard: View {
    @ObservedObject var model: ReaderModel
    let c: Composer
    let pal: Palette
    let number: Int?
    @FocusState private var focused: Bool
    private var text: Binding<String> {
        Binding(get: { model.composer?.text ?? "" }, set: { model.composer?.text = $0 })
    }

    var body: some View {
        card(pal, stroke: pal.accent.ui) {
            HStack(spacing: 7) {
                if let number { Badge(number: number, pal: pal) } else {
                    Image(systemName: "pencil").font(.system(size: 10, weight: .semibold)).foregroundStyle(pal.accent.ui)
                }
                Text("“\(excerpt)”").font(.newsreader(12.5, italic: true)).foregroundStyle(pal.mute.ui).lineLimit(1)
            }
            TextField(c.kind == .comment ? "Add a comment" : "Replace with", text: text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.inter(12.5))
                .foregroundStyle(pal.ink.ui)
                .lineSpacing(3)
                .lineLimit(1...12)
                .focused($focused)
            HStack(spacing: 10) {
                if let id = c.id {
                    Button("Delete") { model.delete(id) }.buttonStyle(.plain).font(.inter(11)).foregroundStyle(pal.mute.ui)
                }
                Spacer()
                Button("Esc") { model.cancelComposer() }
                    .buttonStyle(.plain).font(.inter(11)).foregroundStyle(pal.mute.ui)
                    .keyboardShortcut(.cancelAction)
                Button(action: model.saveComposer) {
                    HStack(spacing: 6) {
                        Text(c.kind == .comment ? "Comment" : "Suggest").font(.inter(11.5, 600))
                        Text("⌘↵").font(.inter(10)).opacity(0.55)
                    }
                    .foregroundStyle(pal.page.ui)
                    .padding(.horizontal, 11)
                    .frame(height: 22)
                    .background(Capsule().fill(pal.ink.ui))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(c.kind == .comment && c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .onAppear { focused = true }
    }

    private var excerpt: String {
        let words = c.quote.split(whereSeparator: \.isWhitespace)
        return words.count > 5 ? words.prefix(5).joined(separator: " ") + "…" : words.joined(separator: " ")
    }
}

/// Header: "3 comments · 1 edit" and Copy changes ⇧⌘C, which turns into ✓ Copied (PRD §11.4, §11.5).
struct ReviewSummary: View {
    @ObservedObject var model: ReaderModel
    let pal: Palette

    var body: some View {
        HStack(spacing: 10) {
            Text(model.summary).font(.inter(11)).foregroundStyle(pal.mute.ui)
            Button(action: model.copyChanges) {
                HStack(spacing: 6) {
                    Image(systemName: model.copied ? "checkmark" : "doc.on.clipboard").font(.system(size: 10, weight: .semibold))
                    Text(model.copied ? "Copied" : "Copy changes").font(.inter(11.5, 600))
                    if !model.copied { Text("⇧⌘C").font(.inter(10)).opacity(0.6) }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 24)
                .background(Capsule().fill(pal.accent.ui))
            }
            .buttonStyle(.plain)
        }
    }
}

/// The popover after copying: format, preview, review prompt, Clear review (PRD §11.5).
struct CopyPanel: View {
    @ObservedObject var model: ReaderModel
    @ObservedObject private var prefs = Prefs.shared
    let pal: Palette
    @State private var editingPrompt = false
    @Environment(\.undoManager) private var undo

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(pal.accent.ui)
                    .frame(width: 18, height: 18).background(Circle().fill(pal.accent.ui.opacity(0.12)))
                Text("Copied to clipboard").font(.inter(12.5, 600)).foregroundStyle(pal.ink.ui)
                Spacer()
                Text("\(model.words) words · \(model.summary)").font(.inter(11)).foregroundStyle(pal.mute.ui)
            }
            HStack {
                Text("Format").font(.inter(11.5)).foregroundStyle(pal.mute.ui)
                Spacer()
                HStack(spacing: 0) { ForEach(ExportFormat.allCases) { segment($0) } }
                    .padding(2).background(Capsule().fill(pal.switchbg.ui))
            }
            ScrollView {
                Text(model.exportText())
                    .font(.custom("JetBrainsMono-Regular", size: 11))
                    .foregroundStyle(pal.body.ui)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(14)
            }
            .frame(height: 250)
            .background(RoundedRectangle(cornerRadius: 8).fill(pal.codebg.ui))
            HStack {
                Toggle(isOn: $prefs.includePrompt) {
                    Text("Start with review prompt").font(.inter(12)).foregroundStyle(pal.ink.ui)
                }
                .toggleStyle(.checkbox)
                .tint(pal.accent.ui)
                Spacer()
                Button(editingPrompt ? "Done" : "Edit prompt") { editingPrompt.toggle() }
                    .buttonStyle(.plain).font(.inter(11.5)).foregroundStyle(pal.accent.ui)
            }
            if editingPrompt {
                TextField("Prompt", text: $prefs.prompt, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .font(.inter(12))
                    .lineLimit(2...6)
            }
            Divider()
            HStack {
                Text("Comments stay on this Mac. \(model.fileName) is unchanged.").font(.inter(11)).foregroundStyle(pal.mute.ui)
                Spacer()
                Button("Clear review") { model.clearReview(undo: undo) }
                    .buttonStyle(.plain).font(.inter(11.5)).foregroundStyle(pal.accent.ui)
            }
        }
        .padding(18)
        .frame(width: 460)
        .background(RoundedRectangle(cornerRadius: 12).fill(pal.page.ui))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(pal.line.ui))
        .shadow(color: .black.opacity(0.12), radius: 20, y: 8)
        // The clipboard follows the settings shown here.
        .onChange(of: prefs.exportFormat) { model.copyChanges() }
        .onChange(of: prefs.includePrompt) { model.copyChanges() }
        .onChange(of: prefs.prompt) { model.copyChanges() }
    }

    private func segment(_ f: ExportFormat) -> some View {
        let on = prefs.exportFormat == f
        return Text(f.title)
            .font(.inter(11, on ? 500 : 400))
            .foregroundStyle(on ? pal.ink.ui : pal.mute.ui)
            .padding(.horizontal, 11)
            .frame(height: 22)
            .background { if on { Capsule().fill(pal.seg.ui).shadow(color: .black.opacity(0.08), radius: 1.5, y: 1) } }
            .contentShape(Capsule())
            .onTapGesture { prefs.exportFormat = f }
    }
}
