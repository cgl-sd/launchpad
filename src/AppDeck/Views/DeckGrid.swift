import SwiftUI

struct DeckGrid: View {
    let store: DeckStore
    let metrics: DeckGridMetrics
    let accent: Color
    var pageInset: CGFloat = 0
    var folderItems: [DeckItem]?
    var folderTrayFrame: CGRect = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.displayScale) private var displayScale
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
        .onChange(of: isPaged, initial: true) { _, paged in
            if !folder { store.drag.scrolling = !paged }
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
                : nil
        } else {
            nil
        }

        let pixels = Int((metrics.iconSize * displayScale).rounded())
        return DeckPager(
            requestedPage: page,
            pageCount: count,
            swipe: store.swipe,
            active: isActive,
            retainedPage: retained,
            prefetch: { page in
                guard ranges.indices.contains(page) else { return }
                let slice = items[ranges[page]]
                let decoding = Task.detached(priority: .utility) {
                    for item in slice {
                        guard !Task.isCancelled else { return }
                        switch item {
                        case .app(let app):
                            _ = AppIcons.image(for: app, miniature: false, pixels: pixels)
                        case .folder(_, let members):
                            for app in members.prefix(9) { _ = AppIcons.image(for: app, miniature: true) }
                        }
                    }
                }
                await withTaskCancellationHandler {
                    await decoding.value
                } onCancel: { decoding.cancel() }
            }
        ) { index in
            if ranges.indices.contains(index) {
                DeckPageCanvas(
                    items: items[ranges[index]],
                    pageIndex: index,
                    metrics: metrics,
                    folder: folder,
                    isActive: isActive,
                    accent: accent,
                    store: store
                )
                .equatable()
                .padding(.horizontal, pageInset)
            } else {
                Color.clear.allowsHitTesting(false)
            }
        }
        .padding(.horizontal, -pageInset)
    }

    private func scrollingGrid(_ items: [DeckItem]) -> some View {
        let layout = store.drag.homeVisualLayout(for: items[...], pageIndex: 0, capacity: items.count)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: metrics.columns),
                    spacing: 0
                ) {
                    ForEach(Array(layout.enumerated()), id: \.element.item.id) { offset, entry in
                        let item = entry.item
                        DeckTile(
                            item: item,
                            metrics: metrics,
                            inFolder: folder,
                            isSelected: isActive && store.isSelected(item.id, at: offset),
                            accent: accent,
                            store: store
                        )
                        .frame(height: metrics.rowHeight, alignment: .top)
                        .offset(
                            x: CGFloat(entry.slot % metrics.columns - offset % metrics.columns) * metrics.tileWidth,
                            y: CGFloat(entry.slot / metrics.columns - offset / metrics.columns) * metrics.rowHeight
                        )
                        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: entry.slot)
                        .id(item.id)
                    }
                }
                .background {
                    GeometryReader { proxy in
                        Color.clear.onChange(of: proxy.frame(in: .named("deckRoot")).minY, initial: true) { _, y in
                            store.drag.scrollContentY = y
                        }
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
private struct DeckPageCanvas: View, Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.pageIndex == rhs.pageIndex && lhs.metrics == rhs.metrics &&
        lhs.folder == rhs.folder &&
        lhs.isActive == rhs.isActive && lhs.accent == rhs.accent &&
        lhs.store === rhs.store && lhs.items.startIndex == rhs.items.startIndex &&
        lhs.items == rhs.items
    }

    let items: ArraySlice<DeckItem>
    let pageIndex: Int
    let metrics: DeckGridMetrics
    let folder: Bool
    let isActive: Bool
    let accent: Color
    let store: DeckStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let layout = folder
            ? store.drag.folderVisualLayout(for: items)
            : store.drag.homeVisualLayout(for: items, pageIndex: pageIndex, capacity: metrics.capacity)
        let gridWidth = CGFloat(metrics.columns) * metrics.tileWidth
        let gridHeight = CGFloat(metrics.rows) * metrics.rowHeight

        ZStack(alignment: .topLeading) {
            ForEach(layout, id: \.item.tileIdentity) { entry in
                let globalIndex = items.startIndex + entry.slot
                DeckTile(
                    item: entry.item,
                    metrics: metrics,
                    inFolder: folder,
                    isSelected: isActive && store.isSelected(entry.item.id, at: globalIndex),
                    accent: accent,
                    store: store
                )
                .modifier(TilePosition(slot: CGFloat(entry.slot), metrics: metrics))
                .opacity(entry.overflow ? 0 : 1)
                .animation(
                    reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.90),
                    value: entry.slot
                )
            }
        }
        .frame(width: gridWidth, height: gridHeight, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// Interpolate along a row. At a line break the tile leaves through the
/// trailing edge and reappears at the leading edge of the following row.
private struct TilePosition: ViewModifier, Animatable {
    nonisolated var slot: CGFloat
    let metrics: DeckGridMetrics

    nonisolated var animatableData: CGFloat {
        get { slot }
        set { slot = newValue }
    }

    func body(content: Content) -> some View {
        let columns = CGFloat(metrics.columns)
        let index = max(0, slot)
        let row = floor((index + 0.5) / columns)
        let column = index - row * columns
        let edge = min(column + 0.5, columns - column - 0.5)
        let x = (column + 0.5) * metrics.tileWidth
        let y = (row + 0.5) * metrics.rowHeight - 2.5
        content
            .opacity(min(1, max(0, 2 * edge)))
            .position(x: (x * 2).rounded() / 2, y: (y * 2).rounded() / 2)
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
    var folderPageCount: Int?

    var body: some View {
        // While the folder fades out, the store's active page is already the launcher's.
        let pageCount = folderPageCount ?? store.pageCount
        Group {
            if pageCount > 1 {
                let page = folderPageCount == nil ? store.currentPage : min(store.folderPage, pageCount - 1)
                if pageCount <= 15 {
                    HStack(spacing: 0) {
                        ForEach(0..<pageCount, id: \.self) { index in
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
                        pageButton(-1, page: page, count: pageCount)
                        Text("Page \(page + 1) of \(pageCount)")
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                        pageButton(1, page: page, count: pageCount)
                    }
                }
            }
        }
        .background {
            if folderPageCount == nil || store.isBrowsingFolder {
                GeometryReader { geometry in
                    let frame = geometry.frame(in: .named("deckRoot"))
                    Color.clear
                        .onChange(of: store.showCount, initial: true) { store.paginationFrame = frame }
                        .onChange(of: frame) { _, updated in store.paginationFrame = updated }
                }
            }
        }
    }

    private func pageButton(_ offset: Int, page: Int, count: Int) -> some View {
        let destination = page + offset
        let enabled = (0..<count).contains(destination)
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
