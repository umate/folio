import AppKit
import SwiftUI

enum Mode { case read, source }

/// One window's state: the rendered page, the rail and scroll position.
@MainActor
final class ReaderModel: ObservableObject {
    static let topInset: CGFloat = 92

    @Published var mode: Mode = .read
    @Published private(set) var rail: [RailItem] = []
    @Published private(set) var current = 0
    @Published private(set) var progress: Double = 0
    @Published private(set) var scrolling = false
    @Published var copiedCode = false

    weak var textView: PageTextView?
    let url: URL?
    private(set) var source: String
    private var result: RenderResult?
    private var sourceLineStarts: [Int] = []
    private var railY: [CGFloat] = []
    private var renderKey = ""
    private var shownMode: Mode = .read  // what the text view shows, which lags `mode` until `apply`
    private var idle: Task<Void, Never>?
    private var expanded: Set<Int> = []
    private var lastStyle: (Palette, Bool, ThemeName, Double)?

    init(text: String, url: URL?) {
        source = text
        self.url = url
    }

    var fileName: String { url?.lastPathComponent ?? "Untitled" }

    /// Re-renders when the text, theme, zoom or mode changed, keeping the same passage on screen.
    func apply(palette: Palette, dark: Bool, theme: ThemeName, zoom: Double) {
        lastStyle = (palette, dark, theme, zoom)
        let key = "\(source.hashValue)|\(theme)|\(dark)|\(zoom)|\(mode)|\(expanded.sorted())"
        guard key != renderKey, let tv = textView else { return }
        let anchor = topSourceLine()
        renderKey = key
        shownMode = mode

        let z = CGFloat(zoom)
        let text: NSAttributedString
        if mode == .read {
            let r = Renderer(palette: palette, zoom: z, baseURL: url, expanded: expanded).render(source, modified: modificationDate)
            result = r
            text = r.text
            tv.columnWidth = Renderer.column * z
        } else {
            let (s, starts) = SourceRenderer.render(source, palette: palette, zoom: z)
            sourceLineStarts = starts
            text = s
            tv.columnWidth = Renderer.column * z
        }
        tv.backgroundColor = palette.page
        tv.selectedTextAttributes = [.backgroundColor: palette.hilite.withAlphaComponent(0.7)]
        tv.linkTextAttributes = [.foregroundColor: palette.accent, .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
        tv.setFrameSize(tv.frame.size) // re-centre for the new column width
        tv.textStorage?.setAttributedString(text)
        layoutChanged()
        // After AppKit's own scroll-to-selection that follows replacing the text.
        DispatchQueue.main.async { [self] in
            if let anchor { scroll(toSourceLine: anchor, animated: false) } else { scroll(toY: 0, animated: false) }
        }
    }

    func setSource(_ text: String) {
        source = text
    }

    private var modificationDate: Date? {
        url.flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
    }

    // MARK: Layout and scrolling

    func layoutChanged() {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        lm.ensureLayout(for: tc)
        // The rail stays in Source mode, mapped through each block's source line.
        if let r = result {
            rail = r.rail
            railY = r.rail.map { item in
                if mode == .read { return y(ofCharacter: item.location) }
                return y(ofCharacter: sourceLineStarts.isEmpty ? 0 : sourceLineStarts[min(item.sourceLine - 1, sourceLineStarts.count - 1)])
            }
        }
        scrolled()
    }

    private func y(ofCharacter i: Int) -> CGFloat {
        guard let tv = textView, let lm = tv.layoutManager, let length = tv.textStorage?.length, length > 0 else { return 0 }
        let glyph = lm.glyphIndexForCharacter(at: min(i, length - 1))
        return lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + tv.textContainerOrigin.y
    }

    func scrolled() {
        guard let tv = textView, let clip = tv.enclosingScrollView?.contentView else { return }
        let top = clip.bounds.minY
        let height = clip.bounds.height
        let maxScroll = max(1, tv.frame.height - height)
        progress = min(1, max(0, top / maxScroll))
        // The current section is the last one starting above a third of the way down the window.
        let line = top + height * 0.33
        current = max(0, (railY.lastIndex(where: { $0 <= line }) ?? 0))
        if top >= maxScroll - 1, !railY.isEmpty { current = railY.count - 1 }

        scrolling = true
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self?.scrolling = false }
        }
    }

    func scroll(toRail index: Int) {
        guard railY.indices.contains(index) else { return }
        scroll(toY: railY[index] - 40, animated: true)
        if mode == .read { flash(location: rail[index].location) }
    }

    private func scroll(toY y: CGFloat, animated: Bool) {
        guard let tv = textView, let scroll = tv.enclosingScrollView else { return }
        let maxY = max(0, tv.frame.height - scroll.contentView.bounds.height)
        let target = NSPoint(x: 0, y: min(max(0, y), maxY))
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                scroll.contentView.animator().setBoundsOrigin(target)
            } completionHandler: {
                MainActor.assumeIsolated { scroll.reflectScrolledClipView(scroll.contentView) }
            }
        } else {
            scroll.contentView.setBoundsOrigin(target)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    /// The heading flashes once so the reader lands on it.
    private func flash(location: Int) {
        guard let tv = textView, let storage = tv.textStorage, location < storage.length else { return }
        let range = (storage.string as NSString).paragraphRange(for: NSRange(location: location, length: 0))
        let color = (storage.attribute(.foregroundColor, at: location, effectiveRange: nil) as? NSColor) ?? .textColor
        tv.layoutManager?.addTemporaryAttribute(.backgroundColor, value: color.withAlphaComponent(0.08), forCharacterRange: range)
        Task { [weak tv] in
            try? await Task.sleep(for: .milliseconds(600))
            tv?.layoutManager?.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
        }
    }

    // MARK: Read / Source mapping

    /// The source line of the passage at the top of the window.
    private func topSourceLine() -> Int? {
        guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer, (tv.textStorage?.length ?? 0) > 0,
              let clip = tv.enclosingScrollView?.contentView, clip.bounds.minY > 1 else { return nil }
        let point = NSPoint(x: 0, y: clip.bounds.minY + 60 - tv.textContainerOrigin.y)
        let glyph = lm.glyphIndex(for: point, in: tc)
        let char = lm.characterIndexForGlyph(at: glyph)
        if shownMode == .read {
            return result?.rail.last(where: { $0.location <= char })?.sourceLine
        }
        return (sourceLineStarts.lastIndex(where: { $0 <= char }) ?? 0) + 1
    }

    private func scroll(toSourceLine line: Int, animated: Bool) {
        let char: Int
        if mode == .read {
            guard let item = result?.rail.last(where: { $0.sourceLine <= line }) else { return }
            char = item.location
        } else {
            guard !sourceLineStarts.isEmpty else { return }
            char = sourceLineStarts[min(max(0, line - 1), sourceLineStarts.count - 1)]
        }
        scroll(toY: y(ofCharacter: char) - 60, animated: animated)
    }

    func toggleMode() {
        mode = mode == .read ? .source : .read
    }

    // MARK: Actions

    func toggleDetails(_ index: Int) {
        if expanded.remove(index) == nil { expanded.insert(index) }
        if let (p, d, t, z) = lastStyle { apply(palette: p, dark: d, theme: t, zoom: z) }
    }

    func copyCode(_ index: Int) {
        guard let r = result, r.codeBlocks.indices.contains(index) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(r.codeBlocks[index], forType: .string)
        copiedCode = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            self?.copiedCode = false
        }
    }
}
