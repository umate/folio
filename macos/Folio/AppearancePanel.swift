import SwiftUI

/// The Appearance popover (PRD §10): Auto / Light / Dark, five themes, text size and column width.
struct AppearancePanel: View {
    let pal: Palette
    let dark: Bool
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            caps("Appearance")
            segmented(AppearanceMode.allCases, modeSegment)
            Text(caption)
                .font(.inter(10.5))
                .foregroundStyle(pal.mute.ui)
                .padding(.top, 10)

            divider
            caps("Theme")
            HStack(spacing: 0) {
                ForEach(ThemeName.allCases) { theme in
                    swatch(theme).frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 10)
            Text("Each theme has a light and a dark version. Auto picks the one that matches macOS.")
                .font(.inter(10.5))
                .foregroundStyle(pal.mute.ui)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)

            divider
            caps("Text size")
            segmented(TextSize.allCases, sizeSegment)

            divider
            caps("Width")
            segmented(ColumnWidth.allCases, widthSegment)
        }
        .padding(16)
        .frame(width: 300)
        .background(RoundedRectangle(cornerRadius: 12).fill(pal.page.ui))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(pal.line.ui))
    }

    private var caption: String {
        switch prefs.appearance {
        case .auto: "Following macOS · \(dark ? "Dark" : "Light") right now"
        case .light: "Always light"
        case .dark: "Always dark"
        }
    }

    private var divider: some View {
        Rectangle().fill(pal.line.ui).frame(height: 1).padding(.vertical, 14)
    }

    private func caps(_ s: String) -> some View {
        Text(s.uppercased())
            .font(.inter(10, 600))
            .tracking(1)
            .foregroundStyle(pal.mute.ui)
    }

    private func modeSegment(_ mode: AppearanceMode) -> some View {
        let on = prefs.appearance == mode
        let icon = switch mode { case .auto: "display"; case .light: "sun.max"; case .dark: "moon" }
        return HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11))
            Text(mode.title).font(.inter(12, on ? 500 : 400))
        }
        .foregroundStyle(on ? pal.ink.ui : pal.mute.ui)
        .segment(on: on, pal: pal) { prefs.appearance = mode }
    }

    /// A page with a text block as wide as the setting.
    private func widthSegment(_ w: ColumnWidth) -> some View {
        let on = prefs.width == w
        return RoundedRectangle(cornerRadius: 2)
            .strokeBorder(on ? pal.ink.ui : pal.mute.ui, lineWidth: 1)
            .frame(width: 26, height: 16)
            .overlay(VStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { _ in Capsule().frame(width: 18 * w.points / ColumnWidth.wider.points, height: 1.5) }
            }.foregroundStyle(on ? pal.ink.ui : pal.mute.ui))
            .segment(on: on, pal: pal) { prefs.width = w }
            .help(w.title)
    }

    /// An "A" as big as the setting.
    private func sizeSegment(_ t: TextSize) -> some View {
        let on = prefs.textSize == t
        return Text("A")
            .font(.inter(13 * t.scale, on ? 500 : 400))
            .foregroundStyle(on ? pal.ink.ui : pal.mute.ui)
            .frame(height: 16)
            .segment(on: on, pal: pal) { prefs.textSize = t }
            .help(t.title)
    }

    /// A row of equal segments on the switch background.
    private func segmented<T: Identifiable, V: View>(_ items: [T], _ item: @escaping (T) -> V) -> some View {
        HStack(spacing: 0) { ForEach(items) { item($0) } }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 8).fill(pal.switchbg.ui))
            .padding(.top, 10)
    }

    private func swatch(_ theme: ThemeName) -> some View {
        let on = prefs.theme == theme
        let light = theme.palette(dark: false), night = theme.palette(dark: true)
        return VStack(spacing: 6) {
            HStack(spacing: 0) {
                light.page.ui
                night.page.ui
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(Circle().fill((dark ? night : light).accent.ui).frame(width: 9, height: 9))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(pal.line.ui))
            .padding(3)
            .overlay {
                if on { RoundedRectangle(cornerRadius: 10).strokeBorder(pal.accent.ui, lineWidth: 1.5) }
            }
            Text(theme.title)
                .font(.inter(11, on ? 600 : 400))
                .foregroundStyle(on ? pal.ink.ui : pal.mute.ui)
        }
        .contentShape(Rectangle())
        .onClick { prefs.theme = theme }
    }
}

extension View {
    /// One segment of a `segmented` row; the selected one is a raised tile.
    func segment(on: Bool, pal: Palette, action: @escaping () -> Void) -> some View {
        frame(maxWidth: .infinity)
            .frame(height: 28)
            .background {
                if on { RoundedRectangle(cornerRadius: 6).fill(pal.seg.ui).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(pal.line.ui)) }
            }
            .contentShape(Rectangle())
            .onClick(action)
    }
}
