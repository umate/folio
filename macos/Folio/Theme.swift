import AppKit
import SwiftUI

/// The 13 colour roles every theme defines (PRD §10). Values come from the design file's `theme` axis.
struct Palette {
    let desk, page, ink, body, mute, faint, accent, codebg, line, hilite, str, switchbg, seg: NSColor
}

enum ThemeName: String, CaseIterable, Identifiable {
    case ink, moss, tide, blush, lilac
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    func palette(dark: Bool) -> Palette { dark ? Self.table[self]!.1 : Self.table[self]!.0 }

    private static func p(_ hex: [UInt32]) -> Palette {
        let c = hex.map { h in
            NSColor(srgbRed: CGFloat(h >> 16 & 0xFF) / 255, green: CGFloat(h >> 8 & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: 1)
        }
        return Palette(desk: c[0], page: c[1], ink: c[2], body: c[3], mute: c[4], faint: c[5], accent: c[6],
                       codebg: c[7], line: c[8], hilite: c[9], str: c[10], switchbg: c[11], seg: c[12])
    }

    // Order: desk, page, ink, body, mute, faint, accent, codebg, line, hilite, str, switchbg, seg
    private static let table: [ThemeName: (Palette, Palette)] = [
        .ink: (p([0xEFEEEA, 0xFFFFFF, 0x1C1B19, 0x3A3833, 0x8A877F, 0xDCD9D2, 0xB4442C, 0xF5F4F0, 0xE8E6E1, 0xF7E9AE, 0x3E7B4F, 0xF2F1ED, 0xFFFFFF]),
               p([0x0A0A0B, 0x161514, 0xEEEAE3, 0xC9C4BA, 0x7F7A71, 0x34322F, 0xE8906F, 0x1E1D1B, 0x2A2826, 0x5B4A1C, 0x9CC59A, 0x232220, 0x3A3835])),
        .moss: (p([0xDDE3D6, 0xF3F5EF, 0x1E2A1F, 0x3A4A3B, 0x7C8A7B, 0xCBD4C5, 0xC0522F, 0xE7ECE1, 0xDCE3D5, 0xF1DE8E, 0x3E7B4F, 0xE4E9DE, 0xFFFFFF]),
                p([0x0D120E, 0x151C17, 0xE4EBE0, 0xB8C4B5, 0x708070, 0x2C372E, 0xE68A62, 0x1C251E, 0x232D25, 0x4D4620, 0xA3CC9C, 0x1F2921, 0x34423A])),
        .tide: (p([0xD9E2EA, 0xF2F6F9, 0x14202B, 0x33475A, 0x7A8A99, 0xC7D3DE, 0x1F5FD1, 0xE5ECF2, 0xDCE5EC, 0xFFE58A, 0x1E7A6E, 0xE2E9F0, 0xFFFFFF]),
                p([0x070C12, 0x0F1620, 0xE3EBF3, 0xAEBDCC, 0x677A8D, 0x243243, 0x6FA2FF, 0x16202C, 0x1D2936, 0x4A4420, 0x7FD3C3, 0x18222F, 0x2B3A4D])),
        .blush: (p([0xEDD9D6, 0xFBF2F0, 0x2A1517, 0x553336, 0x9A7A7C, 0xE8CFCB, 0xB0254A, 0xF4E5E2, 0xEEDCD8, 0xF7DE8F, 0x4E7A4A, 0xF2E2DF, 0xFFFFFF]),
                 p([0x120A0B, 0x1C1213, 0xF3E6E4, 0xCDB6B4, 0x8C7372, 0x3A2A2B, 0xF27B98, 0x261A1B, 0x2E2122, 0x4F3E1E, 0xA8CC9C, 0x2A1D1E, 0x45333A])),
        .lilac: (p([0xE1DDEB, 0xF6F4FA, 0x1D1830, 0x423B5C, 0x857F99, 0xD3CDE3, 0x5B3FD0, 0xECE8F4, 0xE2DDEC, 0xE9F28A, 0x2F7A5C, 0xE8E4F1, 0xFFFFFF]),
                 p([0x0C0A12, 0x15121F, 0xEAE6F5, 0xBDB5D3, 0x7C7593, 0x2E2843, 0xA796FF, 0x1D192B, 0x252036, 0x48471F, 0x9AD3B4, 0x221D33, 0x3A3352])),
    ]
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case auto, light, dark
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// Reading column width, Kindle style; ⌘+/⌘− still scale everything.
enum ColumnWidth: String, CaseIterable, Identifiable {
    case narrow, normal, wide, wider
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var points: CGFloat { switch self { case .narrow: 500; case .normal: Renderer.column; case .wide: 740; case .wider: 900 } }
}

/// Text size inside the same column: fewer words per line, not a wider page. ⌘+/⌘− still scale everything.
enum TextSize: String, CaseIterable, Identifiable {
    case small, normal, large, larger
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var scale: Double { switch self { case .small: 0.9; case .normal: 1; case .large: 1.15; case .larger: 1.3 } }
}

/// Global reader settings (PRD: not per file), persisted in UserDefaults.
final class Prefs: ObservableObject {
    static let shared = Prefs()

    @Published var appearance: AppearanceMode {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance"); applyAppearance() }
    }
    @Published var theme: ThemeName {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme") }
    }
    @Published var zoom: Double {
        didSet { UserDefaults.standard.set(zoom, forKey: "zoom") }
    }
    @Published var width: ColumnWidth {
        didSet { UserDefaults.standard.set(width.rawValue, forKey: "width") }
    }
    @Published var textSize: TextSize {
        didSet { UserDefaults.standard.set(textSize.rawValue, forKey: "textSize") }
    }
    private init() {
        let d = UserDefaults.standard
        appearance = AppearanceMode(rawValue: d.string(forKey: "appearance") ?? "") ?? .auto
        theme = ThemeName(rawValue: d.string(forKey: "theme") ?? "") ?? .ink
        zoom = d.object(forKey: "zoom") as? Double ?? 1
        width = ColumnWidth(rawValue: d.string(forKey: "width") ?? "") ?? .normal
        textSize = TextSize(rawValue: d.string(forKey: "textSize") ?? "") ?? .large
    }

    /// NSApp.appearance rather than SwiftUI's preferredColorScheme, which can't return to following the system.
    func applyAppearance() {
        NSApp.appearance = switch appearance {
        case .auto: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    func zoomIn() { zoom = min(zoom + 0.1, 2) }
    func zoomOut() { zoom = max(zoom - 0.1, 0.7) }
}

extension NSColor {
    var ui: Color { Color(nsColor: self) }
}
