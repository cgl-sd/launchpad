import SwiftUI

/// Keep the neighbors ready before a gesture. Move the track as one view so
/// pointer samples never rebuild the ForEach or the individual tile canvases.
struct DeckPager<Page: View>: View {
    let requestedPage: Int
    let pageCount: Int
    let swipe: DeckSwipeState
    let active: Bool
    let retainedPage: Int?
    let prefetch: @MainActor (Int) async -> Void
    @ViewBuilder let content: (Int) -> Page

    @State private var prepared: Set<Int> = []

    private var mountedPages: [Int] {
        var pages = prepared.filter { $0 < pageCount }
        pages.insert(requestedPage)
        if active {
            if let departure = swipe.departure, departure < pageCount { pages.insert(departure) }
            if swipe.isSwiping || swipe.departure == requestedPage { pages.formUnion(neighbors) }
        }
        if let retainedPage, retainedPage < pageCount { pages.insert(retainedPage) }
        return pages.sorted()
    }

    private var neighbors: ClosedRange<Int> {
        max(0, requestedPage - 1)...min(pageCount - 1, requestedPage + 1)
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                ForEach(mountedPages, id: \.self) { page in
                    content(page)
                        .frame(width: size.width, height: size.height, alignment: .top)
                        .offset(x: CGFloat(page) * size.width)
                        .allowsHitTesting(page == requestedPage)
                        .accessibilityHidden(page != requestedPage)
                }
            }
            .modifier(PageTrack(page: requestedPage, width: size.width, active: active, swipe: swipe))
        }
        .clipped()
        .task(id: [requestedPage, pageCount]) {
            // Bound the retained set even if rapid swipes cancel prefetch.
            prepared.formIntersection(neighbors)
            prepared.insert(requestedPage)
            try? await Task.sleep(for: .milliseconds(170))
            guard !Task.isCancelled else { return }
            for page in neighbors where !prepared.contains(page) {
                await prefetch(page)
                // Decode during motion, but defer building the next offscreen
                // grid until the current animation has finished.
                while (swipe.isSwiping || swipe.departure != nil) && !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(32))
                }
                guard !Task.isCancelled else { return }
                prepared.insert(page)
            }
        }
    }
}

private struct PageTrack: ViewModifier {
    let page: Int
    let width: CGFloat
    let active: Bool
    let swipe: DeckSwipeState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let translation = active && !reduceMotion ? swipe.offset : 0
        content.offset(x: (translation - CGFloat(page)) * width)
    }
}
