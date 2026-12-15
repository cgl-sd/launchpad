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
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(DeckPointerLayout.coordinateSpace))
        } action: { frame in
            store.setPointerViewport(frame, metrics: metrics, folder: folder)
        }
        .onChange(of: metrics, initial: true) { _, value in
            if folder {
                store.folderColumns = value.columns
                store.folderCapacity = value.capacity
            } else {
                store.homeColumns = value.columns
                store.homeCapacity = value.capacity
            }
            if let layout = folder ? store.folderPointerLayout : store.rootPointerLayout {
                store.setPointerViewport(layout.viewport, metrics: value, folder: folder)
            }
        }
        .onChange(of: isPaged) { _, _ in
            if !folder, let layout = store.rootPointerLayout {
                store.setPointerViewport(layout.viewport, metrics: metrics, folder: false)
            }
        }
        .onChange(of: store.options.showNames) { _, _ in
            if let layout = folder ? store.folderPointerLayout : store.rootPointerLayout {
                store.setPointerViewport(layout.viewport, metrics: metrics, folder: folder)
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
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .named(DeckPointerLayout.coordinateSpace))
                    } action: { frame in
                        store.setPointerContent(frame)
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

    private func tiles(_ items: ArraySlice<DeckItem>) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: metrics.columns), spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
                let index = items.startIndex + offset
                DeckTile(
                    item: item,
                    height: metrics.rowHeight,
                    iconSize: metrics.iconSize,
                    isSelected: isActive && (store.selectedIndex == index
                        || (store.isSearching && store.selectedIndex == nil && index == 0)),
                    accent: accent,
                    store: store
                )
                .transition(reduceMotion ? .identity : .scale(scale: 0.70).combined(with: .opacity))
            }
        }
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
                                .frame(width: 7, height: 7)
                                .frame(width: 24, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Page \(index + 1)"))
                        .accessibilityAddTraits(index == page ? .isSelected : [])
                    }
                }
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .named(DeckPointerLayout.coordinateSpace))
                } action: { frame in
                    if !store.isBrowsingFolder { store.paginationFrame = frame }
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
    }
}
