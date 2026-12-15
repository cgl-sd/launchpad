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
            let inset = min(51, max(22, geometry.size.width * 0.041))
            let width = min(1280, max(1, geometry.size.width - 2 * inset))
            let height = max(280, geometry.size.height - 2 * inset)
            let scale = store.options.iconScaleValue
            let columns = max(2, min(10, Int((width - 34) / (store.options.density.columnWidth * scale))))
            let rowHeight = store.options.density.iconSize * scale + 39
            let reserved = store.openFolderID == nil || store.isSearching ? 126.0 : 177.0
            let rows = max(1, min(6, Int(max(1, height - reserved) / rowHeight)))

            VStack(spacing: 18) {
                header
                VStack(spacing: 0) {
                    if let folder = store.openFolder, !store.isSearching {
                        folderHeader(folder)
                        Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                    }
                    grid(columns: columns, rowHeight: rowHeight)
                    if store.isPaged && store.pageCount > 1 {
                        Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                        pagination
                    }
                }
                .frame(maxHeight: .infinity)
                .background(.black.opacity(0.23), in: RoundedRectangle(cornerRadius: 25))
                .overlay(RoundedRectangle(cornerRadius: 25).strokeBorder(.white.opacity(0.11)))
            }
            .frame(width: width, height: height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: columns * rows, initial: true) { _, capacity in
                store.capacity = capacity
            }
            .onChange(of: columns, initial: true) { _, value in
                store.columns = value
            }
        }
        .background {
            ZStack {
                if store.options.frostedBackground { FrostedBackdrop() }
                ZStack {
                    LinearGradient(
                        colors: [Color(red: 0.08, green: 0.14, blue: 0.22), Color(red: 0.047, green: 0.071, blue: 0.12)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                    RadialGradient(
                        colors: [Color(red: 0.15, green: 0.42, blue: 0.41).opacity(0.33), .clear],
                        center: .topTrailing, startRadius: 20, endRadius: 760
                    )
                }
                .opacity(store.options.frostedBackground ? store.options.backgroundOpacity : 1)
            }
            .ignoresSafeArea()
            .onTapGesture { if store.options.clickOutsideToClose { store.dismiss?() } }
            .accessibilityHidden(true)
        }
        .foregroundStyle(ink)
        .preferredColorScheme(.dark)
        .environment(\.colorScheme, .dark)
        .onChange(of: store.showCount, initial: true) { _, _ in searchFocused = true }
        .onReceive(NotificationCenter.default.publisher(for: .focusDeckSearch)) { _ in
            searchFocused = true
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
                    Text("AppDeck")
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
                    .help("Close AppDeck")
                    .accessibilityLabel("Close AppDeck")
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
            .background(Color(red: 0.11, green: 0.17, blue: 0.24), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(accent.opacity(searchFocused ? 0.45 : 0.18)))
            .padding(.horizontal, 124)
        }
    }

    private func folderHeader(_ folder: AppFolder) -> some View {
        HStack(spacing: 12) {
            Button {
                store.openFolderID = nil
            } label: {
                Image(systemName: "chevron.left")
                    .foregroundStyle(accent)
                    .frame(width: 30, height: 30)
                    .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help("Back to apps")
            .accessibilityLabel("Back to apps")
            FolderNameField(folder: folder, store: store)
                .font(.system(size: 18, weight: .semibold))
            Spacer()
        }
        .padding(.horizontal, 24)
        .frame(height: 55)
    }

    @ViewBuilder
    private func grid(columns: Int, rowHeight: CGFloat) -> some View {
        let items = store.items
        if items.isEmpty {
            VStack(spacing: 11) {
                if store.isLoading {
                    ProgressView().controlSize(.small)
                    Text("Finding your apps…")
                } else if store.isSearching {
                    Image(systemName: "magnifyingglass").font(.system(size: 29, weight: .light))
                    Text("No matching apps")
                } else if store.openFolderID != nil {
                    Image(systemName: "folder").font(.system(size: 29, weight: .light))
                    Text("This folder is empty")
                } else {
                    Image(systemName: "square.grid.3x3").font(.system(size: 29, weight: .light))
                    Text("No apps found")
                }
            }
            .foregroundStyle(muted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.isPaged {
            GeometryReader { geometry in
                let page = store.currentPage
                let neighbors = reduceMotion ? page...page : max(0, page - 1)...min(store.pageCount - 1, page + 1)
                ZStack(alignment: .topLeading) {
                    ForEach(neighbors, id: \.self) { index in
                        tileGrid(
                            store.pageItems(items, page: index), firstIndex: index * store.capacity,
                            columns: columns, rowHeight: rowHeight
                        )
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                        .offset(x: reduceMotion ? 0 : CGFloat(index - page) * geometry.size.width + store.swipeOffset * geometry.size.width)
                        .allowsHitTesting(index == page)
                        .accessibilityHidden(index != page)
                    }
                }
                .clipped()
                .background {
                    Color.clear.contentShape(Rectangle()).onTapGesture {
                        if store.options.clickOutsideToClose { store.dismiss?() }
                    }
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.30, extraBounce: 0), value: store.currentPage)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    tileGrid(items[...], firstIndex: 0, columns: columns, rowHeight: rowHeight)
                        .padding(.bottom, 12)
                }
                .onChange(of: store.selectedIndex) { _, selection in
                    guard let selection, items.indices.contains(selection) else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                        proxy.scrollTo(items[selection].id, anchor: .center)
                    }
                }
            }
        }
    }

    private func tileGrid(_ items: ArraySlice<DeckItem>, firstIndex: Int, columns: Int, rowHeight: CGFloat) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
                let index = firstIndex + offset
                DeckTile(
                    item: item,
                    height: rowHeight,
                    isSelected: store.selectedIndex == index || (store.isSearching && store.selectedIndex == nil && index == 0),
                    accent: accent,
                    store: store
                )
                .id(item.id)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { if store.options.clickOutsideToClose { store.dismiss?() } }
        }
    }

    private var pagination: some View {
        ZStack {
            HStack {
                pageButton(-1)
                Spacer()
                pageButton(1)
            }
            if store.pageCount > 1 && store.pageCount <= 15 {
                HStack(spacing: 0) {
                    ForEach(0..<store.pageCount, id: \.self) { page in
                        Button { store.setPage(page) } label: {
                            Capsule()
                                .fill(page == store.currentPage ? accent : .white.opacity(0.26))
                                .frame(width: page == store.currentPage ? 17 : 6, height: 6)
                                .frame(width: 23, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Page \(page + 1)"))
                        .accessibilityAddTraits(page == store.currentPage ? .isSelected : [])
                        .dropDestination(for: String.self) { identifiers, _ in
                            guard store.canArrange, store.openFolderID == nil, let identifier = identifiers.first else { return false }
                            store.moveToPage(identifier, page: page)
                            return true
                        }
                    }
                }
            } else {
                Text("Page \(store.currentPage + 1) of \(store.pageCount)")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(muted)
            }
        }
        .padding(.horizontal, 24)
        .frame(height: 54)
    }

    private func pageButton(_ offset: Int) -> some View {
        let destination = store.currentPage + offset
        let enabled = (0..<store.pageCount).contains(destination)
        return Button { store.setPage(destination) } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(enabled ? ink : muted.opacity(0.4))
                .frame(width: 30, height: 30)
                .background(.white.opacity(enabled ? 0.08 : 0.03), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(offset < 0 ? Text("Previous page") : Text("Next page"))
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

private struct FolderNameField: View {
    let folder: AppFolder
    let store: DeckStore
    @State private var editing = false
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        if editing {
            TextField("Folder name", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 240)
                .focused($focused)
                .onAppear { focused = true; store.isRenamingFolder = true }
                .onDisappear { store.isRenamingFolder = false }
                .onExitCommand { editing = false }
                .onSubmit(commit)
                .onChange(of: focused) { _, value in
                    if !value { commit() }
                }
        } else {
            Button {
                name = folder.name
                editing = true
            } label: {
                HStack(spacing: 8) {
                    Text(folder.name).lineLimit(1)
                    Image(systemName: "pencil")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .buttonStyle(.plain)
            .help("Rename folder")
        }
    }

    private func commit() {
        guard editing else { return }
        store.renameFolder(folder.id, to: name)
        editing = false
        NotificationCenter.default.post(name: .focusDeckSearch, object: nil)
    }
}

extension Notification.Name {
    static let focusDeckSearch = Notification.Name("AppDeck.focusDeckSearch")
}
