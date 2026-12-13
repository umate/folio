import AppKit
import SwiftMath

/// LaTeX math as images for text attachments (PRD §9), typeset by SwiftMath.
enum MathRender {
    /// Returns the image and its descent below the baseline, or nil if the LaTeX doesn't parse.
    static func image(_ latex: String, size: CGFloat, color: NSColor, display: Bool) -> (image: NSImage, descent: CGFloat)? {
        let font = MTFontManager.manager.font(withName: "LibertinusMath-Regular", size: size)
        let label = MTMathUILabel()
        label.font = font
        label.labelMode = display ? .display : .text
        label.textColor = color
        label.latex = latex
        guard label.error == nil else { return nil }
        let size = label.intrinsicContentSize
        guard size.width > 0 else { return nil }
        label.frame = NSRect(origin: .zero, size: size)
        label.layout()
        guard let list = label.displayList else { return nil }
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            list.draw(ctx) // positioned by the label's layout
            return true
        }
        return (image, list.descent) // the label is sized to fit, so the baseline sits at the descent
    }
}
