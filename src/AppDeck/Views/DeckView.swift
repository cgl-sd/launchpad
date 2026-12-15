import SwiftUI

struct DeckView: View {
    @Bindable var store: DeckStore
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let ink = Color(red: 0.91, green: 0.94, blue: 0.98)
    private let accent = Color(red: 0.49, green: 0.92, blue: 0.84)

    var body: some View {
        GeometryReader { geometry in
            screen(size: geometry.size)
        }
        .background { backdrop }
        .foregroundStyle(ink)
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
        .onChange(of: store.showCount, initial: true) { _, _ in searchFocused = !store.isBrowsingFolder }
        .onChange(of: store.openFolderID) { _, id in searchFocused = id == nil }
        .onReceive(NotificationCenter.default.publisher(for: .focusDeckSearch)) { _ in
            if !store.isBrowsingFolder { searchFocused = true }
        }
        .alert(
            "Couldn’t open app",
            isPresented: Binding(
                get: { store.launchError != nil },
                set: { if !$0 { store.launchError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.launchError ?? "")
        }
    }

    private func screen(size: CGSize) -> some View {
        launcher(size: size)
            .allowsHitTesting(!store.isBrowsingFolder)
            .accessibilityHidden(store.isBrowsingFolder)
            .opacity(store.isBrowsingFolder ? 0 : 1)
            .overlayPreferenceValue(DeckFolderAnchors.self) { anchors in
                GeometryReader { geometry in
                    folderOverlay(geometry: geometry, anchors: anchors)
                }
                .allowsHitTesting(store.isBrowsingFolder)
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.29, extraBounce: 0.08), value: store.openFolderID)
    }

    private func folderOverlay(geometry: GeometryProxy, anchors: [String: Anchor<CGRect>]) -> some View {
        ZStack {
            if store.isBrowsingFolder, let folder = store.openFolder {
                let size = geometry.size
                let anchor = anchors[folder.id].map { geometry[$0] }
                Color.black.opacity(0.19)
                    .ignoresSafeArea()
                    .onTapGesture { store.openFolderID = nil }
                    .onDrop(
                        of: [DeckDragPayload.type],
                        delegate: DeckFolderBackdropDropDelegate(store: store)
                    )
                    .accessibilityHidden(true)
                    .transition(.opacity)
                DeckFolderView(folder: folder, store: store, accent: accent, available: size)
                    .transition(folderTransition(from: anchor, in: size))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func folderTransition(from source: CGRect?, in size: CGSize) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        guard let source, CGRect(origin: .zero, size: size).contains(CGPoint(x: source.midX, y: source.midY)) else {
            return .scale(scale: 0.86).combined(with: .opacity)
        }
        let offset = CGSize(width: source.midX - size.width / 2, height: source.midY - size.height / 2)
        return .scale(scale: 0.19).combined(with: .offset(offset)).combined(with: .opacity)
    }

    private func launcher(size: CGSize) -> some View {
        let fullscreen = store.options.display == .fullScreen
        let sides = fullscreen
            ? max(28, min(92, size.width * 0.062585))
            : min(24, max(12, size.width * 0.025))
        let top = fullscreen ? 19 : min(24, max(12, size.height * 0.025))
        let searchGap: CGFloat = fullscreen ? 29 : 19
        let paginationHeight: CGFloat = fullscreen ? 36 : 43
        let available = CGSize(
            width: size.width - 2 * sides,
            height: size.height - top - 40 - searchGap - paginationHeight
        )
        let scale = store.options.iconScaleValue
        // DeckTile reserves 5 pt inside each row; keep the visible row pitch at 139.15 pt.
        let desiredRowHeight = (store.options.density.iconSize + 65.15) * scale
        let metrics = DeckGridMetrics(
            size: available, iconSize: store.options.density.iconSize * scale,
            columnWidth: store.options.density.columnWidth * scale,
            preferredColumns: store.options.columnOverride, preferredRows: store.options.rowOverride,
            preferredRowHeight: desiredRowHeight
        )

        return VStack(spacing: 0) {
            DeckSearchBar(store: store, focused: $searchFocused).padding(.bottom, searchGap)
            DeckGrid(store: store, metrics: metrics, accent: accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .offset(x: fullscreen ? -1 : 0)
                .background {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(perform: closeFromBackground)
                }
                .simultaneousGesture(
                    pageDragGesture(in: available.width),
                    including: store.isPaged && store.pageCount > 1 ? .all : .none
                )
            Group {
                if !store.isBrowsingFolder { DeckPagination(store: store) }
            }
            .frame(height: paginationHeight)
        }
        .padding(.horizontal, sides)
        .padding(.top, top)
        .padding(.bottom, fullscreen ? 0 : 10)
    }

    private var backdrop: some View {
        ZStack {
            if let wallpaper = store.desktopWallpaper, store.options.useDesktopWallpaper, !store.options.frostedBackground {
                GeometryReader { geometry in
                    Image(decorative: wallpaper, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                        .opacity(store.options.wallpaperOpacity)
                }
                Color.black.opacity(store.options.wallpaperDimming)
            } else {
                if store.options.frostedBackground { FrostedBackdrop() }
                LinearGradient(
                    colors: [Color(red: 0.08, green: 0.14, blue: 0.22), Color(red: 0.047, green: 0.071, blue: 0.12)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                .opacity(store.options.frostedBackground ? store.options.backgroundOpacity : 1)
            }
        }
        .ignoresSafeArea()
        .onTapGesture(perform: closeFromBackground)
        .accessibilityHidden(true)
    }

    private func closeFromBackground() {
        if store.options.clickOutsideToClose { store.dismiss?() }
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

}

private struct FrostedBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

extension Notification.Name {
    static let focusDeckSearch = Notification.Name("AppDeck.focusDeckSearch")
}
