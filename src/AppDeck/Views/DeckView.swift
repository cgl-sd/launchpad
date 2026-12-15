import SwiftUI

struct DeckView: View {
    @Bindable var store: DeckStore
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let ink = Color(red: 0.91, green: 0.94, blue: 0.98)
    private let muted = Color(red: 0.66, green: 0.73, blue: 0.83)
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
                Color.black.opacity(0.44)
                    .ignoresSafeArea()
                    .onTapGesture { store.openFolderID = nil }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                DeckFolderView(folder: folder, store: store, accent: accent)
                    .frame(width: min(700, max(1, size.width - 48)), height: min(590, max(1, size.height - 58)))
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
        return .modifier(
            active: DeckFolderMotion(scale: 0.19, offset: offset, opacity: 0.15),
            identity: DeckFolderMotion(scale: 1, offset: .zero, opacity: 1)
        )
    }

    private func launcher(size: CGSize) -> some View {
        let fullscreen = store.options.display == .fullScreen
        let sides = min(fullscreen ? 36 : 24, max(12, size.width * 0.025))
        let top = min(fullscreen ? 38 : 19, max(12, size.height * 0.039))
        let available = CGSize(width: size.width - 2 * sides, height: size.height - top - 112)
        let scale = store.options.iconScaleValue
        let metrics = DeckGridMetrics(
            size: available, iconSize: store.options.density.iconSize * scale,
            columnWidth: store.options.density.columnWidth * scale,
            preferredColumns: store.options.columnOverride, preferredRows: store.options.rowOverride
        )

        return VStack(spacing: 0) {
            header.padding(.bottom, 13)
            DeckGrid(store: store, metrics: metrics, accent: accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { Color.clear.contentShape(Rectangle()).onTapGesture(perform: closeFromBackground) }
            Group {
                if !store.isBrowsingFolder { DeckPagination(store: store) }
            }
            .frame(height: 43)
        }
        .padding(.horizontal, sides)
        .padding(.top, top)
        .padding(.bottom, 10)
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
                        .overlay { Color.black.opacity(store.options.wallpaperDimming) }
                }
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

    private var header: some View {
        ZStack {
            HStack {
                HStack(spacing: 12) {
                    Image(systemName: "square.grid.3x3.fill")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(accent)
                        .frame(width: 37, height: 37)
                        .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(accent.opacity(0.25)))
                        .accessibilityHidden(true)
                    Text("Launchpad")
                        .font(.system(size: 23, weight: .semibold))
                        .tracking(-0.65)
                }
                Spacer()
                HStack(spacing: 8) {
                    Menu {
                        Button("Settings…") { store.showSettings?() }
                        Divider()
                        Picker("Sort by", selection: $store.options.sort) {
                            ForEach(DeckSort.allCases) { sort in Text(sort.title).tag(sort) }
                        }
                        Picker("Display mode", selection: $store.options.display) {
                            ForEach(DisplayMode.allCases) { mode in Text(mode.title).tag(mode) }
                        }
                        Picker("Browsing style", selection: $store.options.browsing) {
                            ForEach(BrowsingMode.allCases) { mode in Text(mode.title).tag(mode) }
                        }
                        Divider()
                        Button("Quit Launchpad") { NSApp.terminate(nil) }
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 14, weight: .medium))
                            .frame(width: 36, height: 36)
                            .background(.white.opacity(0.08), in: Circle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Settings…")
                    Button { store.dismiss?() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Close Launchpad")
                    .accessibilityLabel("Close Launchpad")
                }
            }

            HStack(spacing: 11) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                TextField("Search apps", text: $store.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .focused($searchFocused)
                    .onSubmit { store.activateSelection() }
                    .accessibilityIdentifier("deckSearchField")
                if !store.query.isEmpty {
                    Button { store.query = ""; searchFocused = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(muted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 15)
            .frame(height: 46)
            .frame(maxWidth: 400)
            .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(searchFocused ? 0.35 : 0.18)))
            .padding(.horizontal, 124)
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
