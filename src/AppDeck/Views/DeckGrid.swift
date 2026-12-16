import SwiftUI

struct DeckGrid: View {
    let store: DeckStore
    let metrics: DeckGridMetrics
    let accent: Color
    var folder = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isActive: Bool { folder || !store.isBrowsingFolder }

    var body: some View {
        let items = isActive ? store.items : store.homeItems
        let isPaged = folder || store.options.browsing == .pages
        let count = isPaged ? store.pageCount(for: items.count, capacity: metrics.capacity) : 1
        let requested = folder ? store.folderPage : (store.isSearching ? store.searchPage : store.page)
        let page = min(max(0, requested), count - 1)

        Group {
            if items.isEmpty {
                empty
            } else if isPaged {
                pagedGrid(items, page: page, count: count)
            } else {
                scrollingGrid(items)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Only presses that miss the icon should be eligible to turn the page.
        .background {
            GeometryReader { geometry in
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !folder, isActive, store.options.clickOutsideToClose { store.dismiss?() }
                    }
                    .gesture(
                        pageDragGesture(in: geometry.size.width),
                        including: isActive && isPaged && count > 1 ? .all : .subviews
                    )
            }
        }
        .onChange(of: metrics, initial: true) { _, value in
            if folder {
                store.folderColumns = value.columns
                store.folderCapacity = value.capacity
            } else {
                store.homeColumns = value.columns
                store.homeCapacity = value.capacity
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 11) {
            if store.isLoading {
                ProgressView().controlSize(.small)
                Text("Finding your apps…")
            } else if store.isSearching {
                Image(systemName: "magnifyingglass").font(.system(size: 29, weight: .light))
                Text("No matching apps")
            } else if folder {
                Image(systemName: "folder").font(.system(size: 29, weight: .light))
                Text("This folder is empty")
            } else {
                Image(systemName: "square.grid.3x3").font(.system(size: 29, weight: .light))
                Text("No apps found")
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func pageDragGesture(in width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard !store.isRenamingFolder, store.draggingItemID == nil else { return }
                let dx = value.translation.width
                guard abs(dx) >= abs(value.translation.height) * 0.65 else { return }
                let raw = dx / max(300, width * 0.70)
                let atEdge = (dx > 0 && store.currentPage == 0)
                    || (dx < 0 && store.currentPage == store.pageCount - 1)
                store.swipeOffset = atEdge
                    ? min(max(raw * 0.32, -0.11), 0.11)
                    : min(max(raw, -0.96), 0.96)
            }
            .onEnded { value in
                guard !store.isRenamingFolder, store.draggingItemID == nil else {
                    store.swipeOffset = 0
                    return
                }
                let dx = value.translation.width
                let predicted = value.predictedEndTranslation.width
                let horizontal = abs(dx) >= abs(value.translation.height) * 0.65
                    || abs(predicted) >= abs(value.predictedEndTranslation.height) * 0.65
                let page = store.currentPage
                let atEdge = (dx > 0 && page == 0) || (dx < 0 && page == store.pageCount - 1)
                let reachedDistance = abs(dx) >= max(46, width * 0.12)
                let projected = abs(predicted) >= max(110, width * 0.24)
                let flick = (dx < 0 && predicted < -90) || (dx > 0 && predicted > 90)
                let advance = horizontal && !atEdge && (reachedDistance || projected || flick)
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.28, extraBounce: 0)) {
                    if advance { store.setPage(page + (dx < 0 ? 1 : -1)) }
                    store.swipeOffset = 0
                }
            }
    }

    private func pagedGrid(_ items: [DeckItem], page: Int, count: Int) -> some View {
        DeckPager(
            requestedPage: page, pageCount: count, drag: isActive ? store.swipeOffset : 0,
            turnOffset: store.pageTurnOffset, active: isActive
        ) { index in
            let start = min(index * metrics.capacity, items.count)
            let end = min(start + metrics.capacity, items.count)
            tiles(items[start..<end])
        }
    }

    private func scrollingGrid(_ items: [DeckItem]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                tiles(items[...])
            }
            .onChange(of: store.selectedIndex) { _, selection in
                guard isActive, let selection, items.indices.contains(selection) else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                    proxy.scrollTo(items[selection].id, anchor: .center)
                }
            }
        }
    }

    private func tiles(_ items: ArraySlice<DeckItem>) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: metrics.columns), spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
                let index = items.startIndex + offset
                DeckTile(
                    item: item,
                    height: metrics.rowHeight,
                    iconSize: metrics.iconSize,
                    tileWidth: metrics.tileWidth,
                    inFolder: folder,
                    isSelected: isActive && (store.selectedIndex == index
                        || (store.isSearching && store.selectedIndex == nil && index == 0)),
                    accent: accent,
                    store: store
                )
                .transition(reduceMotion ? .identity : .scale(scale: 0.70).combined(with: .opacity))
            }
        }
        .animation(
            reduceMotion ? nil : .snappy(duration: 0.34, extraBounce: 0.12),
            value: items.map(\.id)
        )
    }
}

struct DeckPagination: View {
    let store: DeckStore

    var body: some View {
        if store.pageCount > 1 {
            let page = store.currentPage
            if store.pageCount <= 15 {
                HStack(spacing: 0) {
                    ForEach(0..<store.pageCount, id: \.self) { index in
                        Button { store.setPage(index) } label: {
                            Circle()
                                .fill(.white.opacity(index == page ? 0.94 : 0.35))
                                .frame(width: 8, height: 8)
                                .frame(width: 20, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Page \(index + 1)"))
                        .accessibilityAddTraits(index == page ? .isSelected : [])
                        .onDrop(
                            of: [DeckDragPayload.type],
                            delegate: DeckPageDropDelegate(page: index, store: store)
                        )
                    }
                }
            } else {
                HStack(spacing: 12) {
                    pageButton(-1, page: page)
                    Text("Page \(page + 1) of \(store.pageCount)")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                    pageButton(1, page: page)
                }
            }
        }
    }

    private func pageButton(_ offset: Int, page: Int) -> some View {
        let destination = page + offset
        let enabled = (0..<store.pageCount).contains(destination)
        return Button { store.setPage(destination) } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.35)
        .disabled(!enabled)
        .accessibilityLabel(offset < 0 ? Text("Previous page") : Text("Next page"))
        .onDrop(
            of: [DeckDragPayload.type],
            delegate: DeckPageDropDelegate(page: destination, store: store)
        )
    }
}
