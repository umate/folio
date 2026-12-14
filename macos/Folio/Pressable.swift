import AppKit
import SwiftUI

/// Everything clickable: pointing-hand cursor, dims a little on hover, more on press.
struct Pressable: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { PressableLabel(configuration: configuration) }

    private struct PressableLabel: View {
        let configuration: Configuration
        @State private var hover = false
        var body: some View {
            configuration.label
                .opacity(configuration.isPressed ? 0.5 : hover ? 0.75 : 1)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.1), value: hover)
                .onHover { hover = $0 }
                .pointer()
        }
    }
}

extension ButtonStyle where Self == Pressable {
    static var pressable: Pressable { Pressable() }
}

extension View {
    /// Pointing-hand cursor while hovered. Set on every move, so the page's I-beam underneath can't win.
    func pointer() -> some View {
        onContinuousHover { phase in
            if case .active = phase { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        }
    }

    /// A tap target with Button behaviour and the pressable look.
    func onClick(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { self }.buttonStyle(.pressable)
    }
}
