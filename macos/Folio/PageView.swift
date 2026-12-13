import AppKit
import SwiftUI

/// The page: a read-only TextKit 1 text view centred in a scroll view. SwiftUI draws everything around it.
struct PageView: NSViewRepresentable {
    let model: ReaderModel

    func makeNSView(context: Context) -> NSScrollView {
        let storage = NSTextStorage()
        let layout = PageLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)

        let text = PageTextView(frame: .zero, textContainer: container)
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = true
        text.drawsBackground = true
        text.usesFindBar = true
        text.isIncrementalSearchingEnabled = true
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.minSize = .zero
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.model = model

        let scroll = NSScrollView()
        scroll.documentView = text
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsetsZero
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak model] _ in
            MainActor.assumeIsolated { model?.scrolled() }
        }
        model.textView = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {}
}

final class PageTextView: NSTextView {
    weak var model: ReaderModel?
    var columnWidth: CGFloat = Renderer.column

    /// Keeps the text column centred at its reading width.
    override func setFrameSize(_ newSize: NSSize) {
        let side = max(48, (newSize.width - columnWidth) / 2)
        let widthChanged = newSize.width != frame.width
        if textContainerInset.width != side {
            textContainerInset = NSSize(width: side, height: ReaderModel.topInset)
        }
        super.setFrameSize(newSize)
        if widthChanged { DispatchQueue.main.async { [weak self] in self?.model?.layoutChanged() } }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let i = characterIndexForInsertion(at: p)
        if i < textStorage?.length ?? 0, let block = textStorage?.attribute(.folioCopy, at: i, effectiveRange: nil) as? Int {
            model?.copyCode(block)
            return
        }
        if i < textStorage?.length ?? 0, let index = textStorage?.attribute(.folioDetails, at: i, effectiveRange: nil) as? Int {
            model?.toggleDetails(index)
            return
        }
        super.mouseDown(with: event)
    }

}

/// Rounds the corners of background fills (inline code, highlights) and fits them to the text height.
final class PageLayoutManager: NSLayoutManager {
    override func fillBackgroundRectArray(_ rectArray: UnsafePointer<NSRect>, count rectCount: Int, forCharacterRange charRange: NSRange, color: NSColor) {
        color.setFill()
        let size = (textStorage?.attribute(.font, at: charRange.location, effectiveRange: nil) as? NSFont)?.pointSize ?? 14
        for i in 0..<rectCount {
            let line = rectArray[i]
            let h = min(line.height, size * 1.5)
            let r = NSRect(x: line.minX, y: line.midY - h / 2 + size * 0.06, width: line.width, height: h)
            NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill()
        }
    }
}

/// Gives the window a 52 pt transparent title bar (an empty unified toolbar), so the traffic lights sit
/// centred in the header row and the page scrolls under it (PRD §5).
struct WindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ChromeView() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class ChromeView: NSView {
        override func viewDidMoveToWindow() {
            guard let w = window, w.toolbar == nil else { return }
            let toolbar = NSToolbar(identifier: "folio")
            toolbar.showsBaselineSeparator = false
            w.toolbar = toolbar
            w.toolbarStyle = .unified
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.titlebarSeparatorStyle = .none
            w.styleMask.insert(.fullSizeContentView)
        }
    }
}
