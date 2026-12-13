import AppKit
import SwiftUI

/// Bundled fonts (Fonts/, registered via ATSApplicationFontsPath). Newsreader and Inter are variable fonts,
/// so weight and optical size are set through their axes.
enum Fonts {
    private static let wght = NSNumber(value: 0x7767_6874)
    private static let opsz = NSNumber(value: 0x6F70_737A)
    private static var cache: [String: NSFont] = [:]

    private static func variable(_ name: String, _ size: CGFloat, _ weight: CGFloat, optical: ClosedRange<CGFloat>) -> NSFont {
        let key = "\(name)|\(size)|\(weight)"
        if let f = cache[key] { return f }
        let axes = [wght: weight, opsz: min(max(size, optical.lowerBound), optical.upperBound)]
        let d = NSFontDescriptor(name: name, size: size).addingAttributes([.variation: axes])
        let f = NSFont(descriptor: d, size: size) ?? .systemFont(ofSize: size)
        cache[key] = f
        return f
    }

    static func serif(_ size: CGFloat, _ weight: CGFloat = 400, italic: Bool = false) -> NSFont {
        variable(italic ? "Newsreader16pt-Italic" : "Newsreader16pt-Regular", size, weight, optical: 6...72)
    }

    static func sans(_ size: CGFloat, _ weight: CGFloat = 400) -> NSFont {
        variable("Inter-Regular", size, weight, optical: 14...32)
    }

    static func mono(_ size: CGFloat, bold: Bool = false) -> NSFont {
        NSFont(name: bold ? "JetBrainsMono-Bold" : "JetBrainsMono-Regular", size: size)
            ?? .monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
    }
}

extension Font {
    static func inter(_ size: CGFloat, _ weight: CGFloat = 400) -> Font { Font(Fonts.sans(size, weight) as CTFont) }
    static func newsreader(_ size: CGFloat, _ weight: CGFloat = 400, italic: Bool = false) -> Font {
        Font(Fonts.serif(size, weight, italic: italic) as CTFont)
    }
}
