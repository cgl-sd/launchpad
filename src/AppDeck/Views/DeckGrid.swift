import SwiftUI

struct DeckGrid: View {
    let store: DeckStore
    let metrics: DeckGridMetrics
    let accent: Color
    var pageInset: CGFloat = 0
    var folderItems: [DeckItem]?
    var folderTrayFrame: CGRect = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var folder: Bool { folderItems != nil }
    private var isActive: Bool { folder == store.isBrowsingFolder }

    var body: some View {
        let items = folderItems ?? (isActive ? store.items : store.homeItems)
        let isPaged = folder || store.options.browsing == .pages
        let ranges = store.pageRanges(
            for: items, capacity: metrics.capacity, home: !folder && !store.isSearching
        )
        let count = isPaged ? ranges.count + (store.pendingPage && !folder ? 1 : 0) : 1
        let requested = folder ? store.folderPage : (store.isSearching ? store.searchPage : store.page)
        let page = min(max(0, requested), count - 1)

        Group {
            if items.isEmpty {
                empty
            } else if isPaged {
                pagedGrid(items, ranges: ranges, page: page, count: count)
            } else {
                scrollingGrid(items)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Report exact grid coordinates in "deckRoot" for hit testing and settle animations.
        .background {
            GeometryReader { geometry in
                let frame = geometry.frame(in: .named("deckRoot"))
                Color.clear
                    .onAppear { recordGeometry(frame) }
                    .onChange(of: frame) { _, updated in recordGeometry(updated) }
                    .onChange(of: metrics) { _, _ in recordGeometry(frame) }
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

    private func recordGeometry(_ frame: CGRect) {
        guard frame.width > 1, frame.height > 1 else { return }
        if folder {
            store.drag.folderGridFrame = frame
            store.drag.folderMetrics = metrics
            if folderTrayFrame.width > 0 {
                store.drag.folderTrayFrame = folderTrayFrame
            }
        } else {
            store.drag.homeGridFrame = frame
            store.drag.homeMetrics = metrics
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

    private func pagedGrid(
        _ items: [DeckItem], ranges: [Range<Int>], page: Int, count: Int
    ) -> some View {
        let retained: Int? = if isActive {
            store.drag.isActive && store.drag.inFolder == folder
                ? store.drag.originPage
                : store.dragOriginPage
        } else {
            nil
        }

        return DeckPager(
            requestedPage: page,
            pageCount: count,
            swipe: store.swipe,
            active: isActive,
            retainedPage: retained
        ) { index in
            if ranges.indices.contains(index) {
                DeckPageCanvas(
                    items: items[ranges[index]],
                    pageIndex: index,
                    metrics: metrics,
                    pageInset: pageInset,
                    folder: folder,
                    isActive: isActive,
                    accent: accent,
                    store: store
                )
                .padding(.horizontal, pageInset)
            } else {
                Color.clear.allowsHitTesting(false)
            }
        }
        .padding(.horizontal, -pageInset)
    }

    private func scrollingGrid(_ items: [DeckItem]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: metrics.columns),
                    spacing: 0
                ) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
                        DeckTile(
                            item: item,
                            pageIndex: 0,
                            slotIndex: offset,
                            height: metrics.rowHeight,
                            iconSize: metrics.iconSize,
                            tileWidth: metrics.tileWidth,
                            inFolder: folder,
                            isSelected: isActive && (store.selectedIndex == offset
                                || (store.isSearching && store.selectedIndex == nil && offset == 0)),
                            accent: accent,
                            store: store
                        )
                        .id(item.id)
                    }
                }
            }
            .onChange(of: store.selectedIndex) { _, selection in
                guard isActive, let selection, items.indices.contains(selection) else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                    proxy.scrollTo(items[selection].id, anchor: .center)
                }
            }
        }
    }
}

/// Separate subview for each page's explicit 2D tile canvas so horizontal swipe
/// transform updates in `DeckPager` do not re-evaluate tile layouts.
private struct DeckPageCanvas: View {
    let items: ArraySlice<DeckItem>
    let pageIndex: Int
    let metrics: DeckGridMetrics
    let pageInset: CGFloat
    let folder: Bool
    let isActive: Bool
    let accent: Color
    let store: DeckStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let layout = folder
            ? store.drag.folderVisualLayout(for: items)
            : store.drag.homeVisualLayout(for: items, pageIndex: pageIndex, capacity: metrics.capacity)
        let tileHeight = metrics.rowHeight - 5
        let gridWidth = CGFloat(metrics.columns) * metrics.tileWidth
        let gridHeight = CGFloat(metrics.rows) * metrics.rowHeight

        ZStack(alignment: .topLeading) {
            ForEach(layout, id: \.item.tileIdentity) { entry in
                let globalIndex = items.startIndex + entry.slot
                let col = entry.slot % max(1, metrics.columns)
                let row = entry.slot / max(1, metrics.columns)
                let rawX: CGFloat = entry.overflow
                    ? gridWidth + pageInset + metrics.tileWidth / 2
                    : CGFloat(col) * metrics.tileWidth + metrics.tileWidth / 2
                let rawY: CGFloat = entry.overflow
                    ? CGFloat(max(0, metrics.rows - 1)) * metrics.rowHeight + tileHeight / 2
                    : CGFloat(row) * metrics.rowHeight + tileHeight / 2
                // Snap tile centers to half-point (exact 2x Retina pixel) boundaries for crisp edges.
                let centerX = (rawX * 2).rounded() / 2
                let centerY = (rawY * 2).rounded() / 2

                DeckTile(
                    item: entry.item,
                    pageIndex: pageIndex,
                    slotIndex: entry.slot,
                    height: metrics.rowHeight,
                    iconSize: metrics.iconSize,
                    tileWidth: metrics.tileWidth,
                    inFolder: folder,
                    isSelected: isActive && !store.drag.isActive && (store.selectedIndex == globalIndex
                        || (store.isSearching && store.selectedIndex == nil && globalIndex == 0)),
                    accent: accent,
                    store: store
                )
                .position(x: centerX, y: centerY)
                .opacity(entry.overflow ? 0.55 : 1)
                .animation(
                    reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84),
                    value: entry.slot
                )
                .animation(
                    reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84),
                    value: entry.overflow
                )
            }
        }
        .frame(width: gridWidth, height: gridHeight, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private extension DeckItem {
    // Keep the target view alive when an app becomes the first miniature of a folder.
    var tileIdentity: String {
        if case .folder(let folder, _) = self { return folder.appIDs.first ?? id }
        return id
    }
}

struct DeckPagination: View {
    let store: DeckStore

    var body: some View {
        Group {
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
        .background {
            GeometryReader { geometry in
                let frame = geometry.frame(in: .named("deckRoot"))
                Color.clear
                    .onAppear { store.paginationFrame = frame }
                    .onChange(of: frame) { _, updated in store.paginationFrame = updated }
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
    }
}
