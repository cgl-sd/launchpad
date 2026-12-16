import SwiftUI

/// Continuous horizontal page track with 1:1 rubber-band tracking and
/// velocity-preserving critically damped spring settling. Reads `DeckSwipeState`
/// locally so 120Hz swipe deltas only update GPU translation offsets.
struct DeckPager<Page: View>: View {
    let requestedPage: Int
    let pageCount: Int
    let swipe: DeckSwipeState
    let active: Bool
    let retainedPage: Int?
    @ViewBuilder let content: (Int) -> Page

    @State private var trackPosition: CGFloat = 0
    @State private var isSettling = false
    @State private var traversedRange: ClosedRange<Int>?
    @State private var settleTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let safePage = clamped(requestedPage)
        let swiping = active && swipe.isSwiping && !reduceMotion
        let drag = swiping ? swipe.offset : 0

        GeometryReader { geometry in
            let livePosition: CGFloat = swiping
                ? (CGFloat(safePage) - drag)
                : trackPosition
            let visible = visiblePages(around: safePage, position: livePosition, swiping: swiping)
            let pages = mountedPages(visible: visible)

            ZStack(alignment: .topLeading) {
                ForEach(pages, id: \.self) { page in
                    let isVisible = visible.contains(page)
                    content(page)
                        .opacity(isVisible ? 1 : 0)
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                        .offset(x: (CGFloat(page) - livePosition) * geometry.size.width)
                        .allowsHitTesting(page == safePage && !swiping)
                        .accessibilityHidden(page != safePage)
                }
            }
        }
        .onAppear {
            snap(to: requestedPage)
        }
        .onChange(of: drag) { _, newDrag in
            guard active, swipe.isSwiping, !reduceMotion else { return }
            settleTask?.cancel()
            settleTask = nil
            isSettling = false
            withTransaction(Transaction(animation: nil)) {
                trackPosition = CGFloat(clamped(requestedPage)) - newDrag
            }
        }
        .onChange(of: requestedPage) { _, newPage in
            animate(to: newPage)
        }
        .onChange(of: swipe.cancelToken) { _, _ in
            animate(to: requestedPage)
        }
        .onChange(of: active) { _, enabled in
            if !enabled { snap(to: requestedPage) }
        }
        .onChange(of: pageCount) { _, _ in
            let safe = clamped(requestedPage)
            if !swipe.isSwiping && !isSettling && abs(trackPosition - CGFloat(safe)) > 0.001 {
                snap(to: safe)
            }
        }
        .onDisappear {
            settleTask?.cancel()
            settleTask = nil
        }
    }

    private func clamped(_ page: Int) -> Int {
        min(max(0, page), max(0, pageCount - 1))
    }

    private func visiblePages(around page: Int, position: CGFloat, swiping: Bool) -> [Int] {
        guard pageCount > 0 else { return [] }
        guard active && (swiping || isSettling || abs(position - CGFloat(page)) > 0.001) else {
            return [page]
        }
        let low = max(0, min(page - 1, Int(floor(position))))
        let high = min(pageCount - 1, max(page + 1, Int(ceil(position))))
        var lower = low
        var upper = high
        if let traversedRange {
            lower = max(0, min(lower, traversedRange.lowerBound))
            upper = min(pageCount - 1, max(upper, traversedRange.upperBound))
        }
        guard lower <= upper else { return [page] }
        return Array(lower...upper)
    }

    private func mountedPages(visible: [Int]) -> [Int] {
        guard let retainedPage, (0..<pageCount).contains(retainedPage), !visible.contains(retainedPage) else {
            return visible
        }
        return visible + [retainedPage]
    }

    private func animate(to target: Int) {
        let safeTarget = clamped(target)
        guard active, !reduceMotion else {
            snap(to: safeTarget)
            return
        }
        settleTask?.cancel()
        let currentLow = clamped(Int(floor(trackPosition)))
        let currentHigh = clamped(Int(ceil(trackPosition)))
        traversedRange = min(currentLow, safeTarget)...max(currentHigh, safeTarget)
        isSettling = true

        let velocity = min(max(swipe.releaseVelocity, -7), 7)
        let spring = Animation.interpolatingSpring(
            mass: 1.0, stiffness: 320, damping: 35.8, initialVelocity: velocity
        )
        withAnimation(spring) {
            trackPosition = CGFloat(safeTarget)
        }

        settleTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled else { return }
            isSettling = false
            traversedRange = nil
            settleTask = nil
        }
    }

    private func snap(to target: Int) {
        settleTask?.cancel()
        settleTask = nil
        isSettling = false
        traversedRange = nil
        withTransaction(Transaction(animation: nil)) {
            trackPosition = CGFloat(clamped(target))
        }
    }
}
