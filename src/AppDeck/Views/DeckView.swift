import SwiftUI

struct DeckView: View {
    @Bindable var store: DeckStore
    @State private var searchActive = false
    @State private var folderFrames: [String: CGRect] = [:]
    @State private var displayedFolder: AppFolder?
    @State private var folderSourceRect: CGRect = .zero
    @State private var folderProgress: CGFloat = 0
    @State private var folderCloseTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let ink = Color(red: 0.91, green: 0.94, blue: 0.98)
    private let accent = Color(red: 0.49, green: 0.92, blue: 0.84)

    var body: some View {
        let presented = store.isPresented && !store.isLoading
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                screen(size: size)
                    .scaleEffect(presented || reduceMotion ? 1 : 1.055)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: presented)

                if let rect = store.selectionRect {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(.white.opacity(0.13))
                        .strokeBorder(.white.opacity(0.52), lineWidth: 0.8)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .allowsHitTesting(false)
                }

                // Floating dragged icon layer sits above pages and open folders.
                if store.drag.isActive, let dragged = store.drag.item {
                    DeckFloatingDragOverlay(
                        item: dragged,
                        drag: store.drag,
                        accent: accent,
                        showNames: store.options.showNames
                    )
                }
            }
            .coordinateSpace(name: "deckRoot")
            .onAppear { store.drag.rootSize = size }
            .onChange(of: size) { _, newSize in store.drag.rootSize = newSize }
            .onPreferenceChange(DeckFolderFramesKey.self) { frames in
                folderFrames = frames
                if let active = displayedFolder, let updated = frames[active.id], updated.width > 1 {
                    folderSourceRect = updated
                }
            }
        }
        .background { DeckBackdrop(store: store, wallpaperFrame: store.wallpaperFrame) }
        .foregroundStyle(ink)
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
        .onChange(of: store.showCount, initial: true) { _, _ in
            searchActive = false
        }
        .onChange(of: store.openFolderID) { _, id in
            if id != nil { searchActive = false }
            handleFolderTransition(to: id)
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusDeckSearch)) { _ in
            if !store.isBrowsingFolder { searchActive = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .blurDeckSearch)) { _ in
            searchActive = false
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
        let clampedProgress = min(max(folderProgress, 0), 1)
        let activeFolder: AppFolder? = displayedFolder.flatMap { shown in
            store.arrangement.folders.first(where: { $0.id == shown.id }) ?? shown
        }

        return ZStack(alignment: .topLeading) {
            launcher(size: size)
                .allowsHitTesting(!store.isBrowsingFolder && displayedFolder == nil)
                .accessibilityHidden(store.isBrowsingFolder)
                .scaleEffect(reduceMotion ? 1 : 1 + 0.055 * clampedProgress)
                .opacity(max(0, 1 - clampedProgress))

            if let folder = activeFolder {
                Color.black.opacity(0.12 * clampedProgress)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !store.drag.isActive { store.openFolderID = nil }
                    }
                    .accessibilityHidden(true)

                let fallback = CGRect(
                    x: size.width / 2 - 40,
                    y: size.height / 2 - 40,
                    width: 80,
                    height: 80
                )
                DeckFolderMorphLayer(
                    folder: folder,
                    sourceRect: folderSourceRect.width > 1 ? folderSourceRect : fallback,
                    available: size,
                    store: store,
                    accent: accent,
                    progress: 1,
                    isInteractive: true
                )
                .opacity(max(0, clampedProgress))
                .scaleEffect(reduceMotion ? 1 : 0.94 + 0.06 * clampedProgress)
                .allowsHitTesting(store.openFolderID == folder.id)
            }
        }
    }

    private func handleFolderTransition(to id: String?) {
        folderCloseTask?.cancel()
        folderCloseTask = nil

        if let id, let folder = store.arrangement.folders.first(where: { $0.id == id }) {
            let captured = folderFrames[id]
            let isAlreadyShown = displayedFolder?.id == id
            displayedFolder = folder
            if let captured, captured.width > 1 {
                folderSourceRect = captured
            }
            if !isAlreadyShown {
                withTransaction(Transaction(animation: nil)) {
                    folderProgress = 0
                }
            }
            if reduceMotion {
                folderProgress = 1
                store.launchingItemID = nil
            } else {
                store.launchingItemID = id
                withAnimation(.easeOut(duration: 0.20)) {
                    folderProgress = 1
                }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(130))
                    if store.launchingItemID == id { store.launchingItemID = nil }
                }
            }
        } else if let closing = displayedFolder {
            if let updated = folderFrames[closing.id], updated.width > 1 {
                folderSourceRect = updated
            }
            if reduceMotion {
                folderProgress = 0
                displayedFolder = nil
                store.launchingItemID = nil
            } else {
                withAnimation(.easeOut(duration: 0.20)) {
                    folderProgress = 0
                }
                folderCloseTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(220))
                    guard !Task.isCancelled, store.openFolderID == nil else { return }
                    displayedFolder = nil
                    folderCloseTask = nil
                }
            }
        } else {
            folderProgress = 0
            store.launchingItemID = nil
        }
    }

    private func launcher(size: CGSize) -> some View {
        let sides = max(28, min(92, size.width * 0.062585))
        let top = max(28, store.screenTopInset + 16)
        let searchGap: CGFloat = 29
        let paginationHeight: CGFloat = 36
        let available = CGSize(
            width: size.width - 2 * sides,
            height: size.height - top - 40 - searchGap - paginationHeight
        )
        let scale = store.options.iconScaleValue
        // Five rows can compress their vertical spacing without shrinking the artwork.
        let desiredRowHeight = (store.options.density.iconSize + 65.15) * scale
        let metrics = DeckGridMetrics(
            size: available, iconSize: store.options.density.iconSize * scale,
            columnWidth: store.options.density.columnWidth * scale,
            preferredColumns: store.options.columnOverride, preferredRows: store.options.rowOverride,
            preferredRowHeight: desiredRowHeight
        )

        return VStack(spacing: 0) {
            DeckSearchBar(store: store, active: $searchActive).padding(.bottom, searchGap)
            DeckGrid(store: store, metrics: metrics, accent: accent, pageInset: sides)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .offset(x: -1)
            Group {
                if !store.isBrowsingFolder { DeckPagination(store: store) }
            }
            .frame(height: paginationHeight)
        }
        .padding(.horizontal, sides)
        .padding(.top, top)
    }
}

private struct DeckFloatingDragOverlay: View {
    let item: DeckItem
    let drag: DeckDragSession
    let accent: Color
    let showNames: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let size = drag.floatingSize
        let center = drag.floatingCenter
        let scale = drag.floatingScale
        let previewingMerge = drag.isDragging && drag.mergeTargetID != nil

        DeckArtwork(item: item, size: size, accent: accent)
            .frame(width: size, height: size)
            .scaleEffect(scale)
            .shadow(
                color: .black.opacity(drag.phase == .dragging ? 0.34 : 0.12),
                radius: drag.phase == .dragging ? 16 : 6,
                x: 0,
                y: drag.phase == .dragging ? 8 : 2
            )
            .opacity(previewingMerge && !reduceTransparency ? 0.60 : drag.settleOpacity)
            .overlay(alignment: .topTrailing) {
                if drag.isDragging && drag.movingIDs.count > 1 {
                    Text(verbatim: String(drag.movingIDs.count))
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 23, minHeight: 23)
                        .background(.red, in: Capsule())
                        .overlay(Capsule().strokeBorder(.white, lineWidth: 1.5))
                        .offset(x: 12, y: -12)
                }
            }
            .position(x: center.x, y: center.y)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.82), value: scale)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct DeckBackdrop: View {
    let store: DeckStore
    let wallpaperFrame: CGRect?

    var body: some View {
        GeometryReader { geometry in
            let frame = wallpaperFrame ?? CGRect(origin: .zero, size: geometry.size)
            ZStack {
                if store.options.useDesktopWallpaper && !store.options.frostedBackground {
                    if let wallpaper = store.desktopWallpaper {
                        Image(decorative: wallpaper, scale: 1)
                            .resizable()
                            .scaledToFill()
                            .frame(width: frame.width, height: frame.height)
                            .opacity(store.options.wallpaperOpacity)
                    }
                    Color.black.opacity(store.options.wallpaperDimming)
                } else {
                    LinearGradient(
                        colors: [Color(red: 0.08, green: 0.14, blue: 0.22), Color(red: 0.047, green: 0.071, blue: 0.12)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                    .opacity(store.options.frostedBackground ? store.options.backgroundOpacity : 1)
                }
            }
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
        }
        .clipped()
        .contentShape(Rectangle())
        .ignoresSafeArea()
        .onTapGesture(perform: closeFromBackground)
        .accessibilityHidden(true)
    }

    private func closeFromBackground() {
        guard !store.drag.isActive else { return }
        if store.isBrowsingFolder {
            store.openFolderID = nil
        } else if store.options.clickOutsideToClose {
            store.dismiss?()
        }
    }
}

extension Notification.Name {
    static let focusDeckSearch = Notification.Name("AppDeck.focusDeckSearch")
    static let blurDeckSearch = Notification.Name("AppDeck.blurDeckSearch")
}
