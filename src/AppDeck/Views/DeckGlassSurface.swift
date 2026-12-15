import DeckGlass
import SwiftUI

struct DeckGlassSurface: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> NSView {
        DeckMakeGlassSurface(radius)
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
