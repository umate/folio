import SwiftUI

/// Progress rail (PRD §8): one bar per heading or top-level block. Read bars are ink, the current one accent,
/// unread ones faint. Always visible but quieter when idle; hover shows a section, click jumps to it.
struct RailView: View {
    @ObservedObject var model: ReaderModel
    let pal: Palette
    @State private var hovered: Int?

    var body: some View {
        GeometryReader { geo in
            let count = max(model.rail.count, 1)
            let step = min(8.5, max(3, (geo.size.height - 80) / CGFloat(count)))
            let quiet = landmarks(step: step)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(model.rail.enumerated()), id: \.offset) { i, item in
                    bar(i, item, quiet: quiet.contains(i))
                        .frame(height: step, alignment: .leading)
                        .contentShape(Rectangle().inset(by: -4))
                        .onHover { hovered = $0 ? i : (hovered == i ? nil : hovered) }
                        .onTapGesture { model.scroll(toRail: i) }
                }
            }
            .contentShape(Rectangle())
            .pointer() // one cursor for the whole rail, so it doesn't flicker between bars
            .opacity(model.scrolling || hovered != nil ? 1 : 0.7)
            .animation(.easeOut(duration: 0.4), value: model.scrolling)
        }
        .frame(width: max(28, model.columnX - 32 - 24)) // stops short of the text column; labels truncate, bars stay
    }

    /// Main sections that keep a faded label, for orientation: the highest heading level used more than once
    /// (a lone H1 is the title). Labels are kept ~18 pt apart; the current and hovered sections win.
    private func landmarks(step: CGFloat) -> Set<Int> {
        let headings = Dictionary(grouping: model.rail.indices.filter { model.rail[$0].isHeading }) { model.rail[$0].level }
        guard let top = headings.keys.sorted().first(where: { headings[$0]!.count > 1 }) else { return [] }
        var taken = [model.current] + (hovered.map { [$0] } ?? [])
        var out = Set<Int>()
        for i in headings[top]! where taken.allSatisfy({ CGFloat(abs($0 - i)) * step >= 18 }) {
            out.insert(i)
            taken.append(i)
        }
        return out
    }

    private func bar(_ i: Int, _ item: RailItem, quiet: Bool) -> some View {
        let current = i == model.current
        let width: CGFloat = current ? 28 : item.isHeading ? (item.level <= 2 ? 22 : 16) : CGFloat(8 + min(7, item.weight / 140))
        let color = current ? pal.accent : i < model.current ? pal.ink : pal.faint
        return HStack(spacing: 12) {
            Rectangle()
                .fill(color.ui)
                .frame(width: width, height: current ? 2 : 1.25)
                .overlay(alignment: .leading) {
                    if model.markedSections.contains(i) {
                        Circle().fill(pal.accent.ui).frame(width: 5, height: 5).offset(x: -10)
                    }
                }
            if model.columnX - 96 >= 80 { // otherwise no room for a readable label next to the text: bars only
                if current {
                    label(item.title, percent: true)
                } else if hovered == i {
                    label(item.title, percent: false)
                } else if quiet {
                    Text(item.title)
                        .font(.newsreader(12, italic: true))
                        .foregroundStyle(pal.accent.ui.opacity(0.45))
                        .lineLimit(1)
                }
            }
        }
    }

    private func label(_ title: String, percent: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(title.isEmpty ? "Top" : title)
                .font(.newsreader(13, italic: true))
                .foregroundStyle((percent ? pal.accent : pal.ink).ui)
                .lineLimit(1)
            if percent {
                Text("\(Int(model.progress * 100))%")
                    .font(.inter(10))
                    .foregroundStyle(pal.mute.ui)
                    .fixedSize()
            }
        }
    }
}
