import SwiftUI

struct DeckPager<Page: View>: View {
    let requestedPage: Int
    let pageCount: Int
    let drag: CGFloat
    let turnOffset: CGFloat
    let active: Bool
    @ViewBuilder let content: (Int) -> Page

    @State private var displayedPage: Int?
    @State private var destination: Int?
    @State private var position: CGFloat = 0
    @State private var revision = 0
    @State private var returningNeighbor: Int?
    @State private var returnTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let anchor = (active ? displayedPage : nil).flatMap(validPage) ?? requestedPage
            let dragOffset = active && !reduceMotion ? drag : 0
            let other = active
                ? (destination.flatMap(validPage) ?? neighbor(of: anchor, drag: dragOffset) ?? returningNeighbor.flatMap(validPage))
                : nil
            let offset = destination == nil ? dragOffset : position

            let pages = [anchor] + (other.map { $0 == anchor ? [] : [$0] } ?? [])
            ZStack(alignment: .topLeading) {
                ForEach(pages, id: \.self) { page in
                    let side: CGFloat = page == anchor ? 0 : (page > anchor ? 1 : -1)
                    content(page)
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                        .offset(x: (side + offset) * geometry.size.width)
                        .allowsHitTesting(page == requestedPage && destination == nil)
                        .accessibilityHidden(page != requestedPage)
                }
            }
            .clipped()
        }
        .onAppear { displayedPage = requestedPage }
        .onChange(of: requestedPage) { oldPage, newPage in shift(from: oldPage, to: newPage) }
        .onChange(of: drag) { oldDrag, newDrag in
            if newDrag == 0 && active && !reduceMotion && destination == nil && displayedPage == requestedPage {
                retainNeighbor(from: oldDrag)
            } else if newDrag != 0 {
                clearReturningNeighbor()
            }
        }
        .onChange(of: active) { _, enabled in
            if !enabled { settle(at: requestedPage) }
        }
        .onChange(of: pageCount) { _, _ in
            if validPage(displayedPage ?? requestedPage) == nil { settle(at: requestedPage) }
        }
        .onDisappear { clearReturningNeighbor() }
    }

    private func validPage(_ page: Int) -> Int? {
        (0..<pageCount).contains(page) ? page : nil
    }

    private func neighbor(of page: Int, drag: CGFloat) -> Int? {
        guard abs(drag) > 0.001 else { return nil }
        return validPage(page + (drag < 0 ? 1 : -1))
    }

    private func shift(from oldPage: Int, to newPage: Int) {
        clearReturningNeighbor()
        let from = destination ?? displayedPage ?? oldPage
        guard active, !reduceMotion, from != newPage, validPage(from) != nil else {
            settle(at: newPage)
            return
        }

        revision += 1
        let request = revision
        let end: CGFloat = newPage > from ? -1 : 1
        withTransaction(Transaction(animation: nil)) {
            displayedPage = from
            destination = newPage
            position = turnOffset
        }
        Task { @MainActor in
            await Task.yield()
            guard revision == request else { return }
            withAnimation(.snappy(duration: 0.28, extraBounce: 0)) {
                position = end
            } completion: {
                if revision == request { settle(at: newPage) }
            }
        }
    }

    private func settle(at page: Int) {
        revision += 1
        clearReturningNeighbor()
        withTransaction(Transaction(animation: nil)) {
            displayedPage = page
            destination = nil
            position = 0
        }
    }

    private func retainNeighbor(from oldDrag: CGFloat) {
        guard let page = neighbor(of: requestedPage, drag: oldDrag) else { return }
        clearReturningNeighbor()
        returningNeighbor = page
        returnTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(310))
            if !Task.isCancelled { returningNeighbor = nil }
        }
    }

    private func clearReturningNeighbor() {
        returnTask?.cancel()
        returnTask = nil
        returningNeighbor = nil
    }
}
