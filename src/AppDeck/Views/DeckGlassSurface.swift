import DeckGlass
import SwiftUI

struct DeckGlassSurface: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> NSView {
        DeckMakeGlassSurface(radius)
    }

    func updateNSView(_ view: NSView, context: Context) {
        DeckUpdateGlassRadius(view, radius)
    }
}

struct FolderGlassSurface: View {
    let radius: CGFloat
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        DeckGlassSurface(radius: radius)
            .overlay {
                // Keep a one-pixel edge visible over the low-contrast blurred desktop.
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.42), .white.opacity(0.08), .white.opacity(0.36)],
                            startPoint: .top, endPoint: .bottom
                        ),
                        lineWidth: 1 / displayScale
                    )
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
