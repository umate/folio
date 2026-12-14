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
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.1)))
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
        .pointer()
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
                    Button { model.delete(mark.id) } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(pal.mute.ui)
                            .frame(width: 18, height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)
                    .help("Delete comment")
                }
            }
            Text(mark.note)
                .font(.inter(12.5))
                .foregroundStyle(pal.ink.ui)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .contentShape(Rectangle())
        .onTapGesture { // click to edit, with its passage on the reading line
            model.scroll(toMark: mark.id)
            model.open(mark.id)
        }
        .pointer()
        .onHover { hover = $0; model.hovered = $0 ? mark.id : (model.hovered == mark.id ? nil : model.hovered) }
    }

    private var when: String {
        Date().timeIntervalSince(mark.created) < 60 ? "just now" : Self.relative.localizedString(for: mark.created, relativeTo: Date())
    }
    private static let relative = RelativeDateTimeFormatter()
}

/// The quiet text buttons on cards and the composer: Delete, Esc.
private func small(_ pal: Palette, _ title: String, action: @escaping () -> Void) -> some View {
    Button(title, action: action).buttonStyle(.pressable).font(.inter(11)).foregroundStyle(pal.mute.ui)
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
                small(pal, "Delete", action: delete)
            }
            Text("“\(mark.quote)”").font(.newsreader(12.5, italic: true)).foregroundStyle(pal.mute.ui).lineLimit(2)
            Text(mark.note).font(.inter(12.5)).foregroundStyle(pal.ink.ui).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Writes a comment or a suggested edit: Return saves, ⇧↵ or ⌘↵ adds a line, Esc cancels (PRD §11.2, §11.3).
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
                .onKeyPress(.return, phases: .down) { press in
                    // Return that confirms an input-method candidate (Japanese, Chinese…) belongs to the text field.
                    if (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true { return .ignored }
                    if !press.modifiers.isDisjoint(with: [.shift, .command]) {
                        NSApp.sendAction(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
                    } else if canSave {
                        model.saveComposer()
                    }
                    return .handled
                }
            HStack(spacing: 10) {
                if let id = c.id {
                    small(pal, "Delete") { model.delete(id) }
                }
                Spacer()
                small(pal, "Esc") { model.cancelComposer() }
                    .keyboardShortcut(.cancelAction)
                Button(action: model.saveComposer) {
                    Text(c.kind == .comment ? "Comment" : "Suggest").font(.inter(11.5, 600))
                    .foregroundStyle(pal.page.ui)
                    .padding(.horizontal, 11)
                    .frame(height: 22)
                    .background(Capsule().fill(pal.ink.ui))
                }
                .buttonStyle(.pressable)
                .disabled(!canSave)
            }
        }
        .onAppear { focused = true }
    }

    private var canSave: Bool { c.kind == .edit || !c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var excerpt: String {
        let words = c.quote.split(whereSeparator: \.isWhitespace)
        return words.count > 5 ? words.prefix(5).joined(separator: " ") + "…" : words.joined(separator: " ")
    }
}

/// Bottom right of the window: "3 comments · 1 edit   Copy changes…  🗑" (PRD §11.4, §11.5).
struct ReviewStrip: View {
    @ObservedObject var model: ReaderModel
    let pal: Palette
    @Environment(\.undoManager) private var undo
    @State private var preview = false
    @State private var confirming = false

    var body: some View {
        HStack(spacing: 12) {
            Text(model.summary).foregroundStyle(pal.mute.ui)
            if confirming {
                Text("Clear all?").foregroundStyle(pal.mute.ui)
                Button("Clear") { confirming = false; model.clearReview(undo: undo) }
                    .font(.inter(11.5, 600)).foregroundStyle(pal.accent.ui)
                Button("Cancel") { confirming = false }.foregroundStyle(pal.mute.ui)
            } else {
                Button("Copy changes…") { preview = true }
                    .font(.inter(11.5, 600))
                    .foregroundStyle(pal.accent.ui)
                    .help("Preview and copy the document with your comments, ready to paste into an AI chat")
                    .popover(isPresented: $preview, arrowEdge: .top) { CopyPreview(model: model, pal: pal) { preview = false } }
                Button { confirming = true } label: {
                    Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(pal.mute.ui)
                        .frame(width: 26, height: 26).contentShape(Rectangle()) // same box as the appearance button above it
                }
                .help("Clear all comments and edits")
            }
        }
        .font(.inter(11.5))
        .buttonStyle(.pressable)
        .frame(height: 28)
        .task(id: confirming) {
            guard confirming else { return }
            try? await Task.sleep(for: .seconds(4))
            confirming = false
        }
    }
}

/// What Copy changes puts on the clipboard, and the button that does it (PRD §11.5).
struct CopyPreview: View {
    let model: ReaderModel // not observed: the preview is a snapshot, not re-rendered on every scroll
    @State private var text = ""
    let pal: Palette
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("The whole document with your \(model.summary) marked inline, after a short prompt.")
                .font(.inter(11.5)).foregroundStyle(pal.mute.ui)
            ScrollView {
                Text(text)
                    .font(.custom("JetBrainsMono-Regular", size: 11))
                    .foregroundStyle(pal.body.ui)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(12)
            }
            .frame(height: 240)
            .background(RoundedRectangle(cornerRadius: 8).fill(pal.codebg.ui))
            HStack {
                Spacer()
                Button {
                    model.copyChanges()
                    done()
                } label: {
                    Text("Copy").font(.inter(12, 600)).foregroundStyle(.white)
                        .padding(.horizontal, 16).frame(height: 26)
                        .background(Capsule().fill(pal.accent.ui))
                }
                .buttonStyle(.pressable)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 420)
        .onAppear { text = model.exportText() }
        .background(pal.page.ui)
    }
}
