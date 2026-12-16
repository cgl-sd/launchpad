import SwiftUI

struct DeckTile: View {
    let item: DeckItem
    let pageIndex: Int
    let pageCount: Int
    let metrics: DeckGridMetrics
    private var iconSize: CGFloat { metrics.iconSize }
    let inFolder: Bool
    let isSelected: Bool
    let accent: Color
    let store: DeckStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isHiddenForDrag = store.drag.hiddenItemID == item.id
            || store.draggingItemID == item.id
            || store.morphingFolderID == item.id
        let isMerging = store.drag.mergeTargetID == item.id || store.mergeTargetID == item.id
        let mergeScale: CGFloat = switch item {
        case .app: 0.90
        case .folder: 1.08
        }
        let isPressed = store.pressedItemID == item.id
        let isLaunching = store.launchingItemID == item.id
        // Reserve the same space on every tile so selection never shifts a label.
        let highlightPadding = metrics.selectionPadding(showNames: store.options.showNames)

        VStack(spacing: 5) {
            artwork
                .frame(width: iconSize, height: iconSize)
                .scaleEffect(isLaunching ? 0.90 : (isPressed ? 0.94 : (isMerging ? mergeScale : 1)))
                .background {
                    if isSelected {
                        SelectionHighlight(store: store, radius: iconSize * 0.34)
                            .padding(-highlightPadding)
                            .allowsHitTesting(false)
                    } else if isMerging, case .app = item {
                        // Leave room for the label in the five-point gap below the icon.
                        RoundedRectangle(cornerRadius: iconSize * 0.27, style: .continuous)
                            .fill(.white.opacity(0.075))
                            .strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(0.40), .white.opacity(0.12), .white.opacity(0.30)],
                                    startPoint: .top, endPoint: .bottom
                                ),
                                lineWidth: 0.75
                            )
                            .shadow(color: .black.opacity(0.25), radius: 1)
                            .padding(-3)
                            .allowsHitTesting(false)
                            .transition(.scale(scale: 0.90).combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isMerging)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: isPressed)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: isLaunching)
                .padding(6)
                .contentShape(Rectangle())
                .onTapGesture {
                    if !store.isPaged { store.activate(item) }
                }
                .padding(-6)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.name)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { store.activate(item) }

            if store.options.showNames {
                Text(item.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 6)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !store.isPaged { store.activate(item) }
                    }
                    .offset(y: inFolder ? 8 : highlightPadding)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: metrics.tileWidth, height: metrics.rowHeight - 5)
        .opacity(isHiddenForDrag ? 0 : 1)
        .allowsHitTesting(!isHiddenForDrag)
        .modifier(TileMenu(item: item, pageIndex: pageIndex, pageCount: pageCount, store: store))
    }

    @ViewBuilder
    private var artwork: some View {
        switch item {
        case .app(let target):
            AppIconView(app: target)
        case .folder(let folder, let apps):
            let hiddenApp = store.drag.hiddenMiniFolderID == folder.id ? store.drag.hiddenMiniAppID : nil
            FolderThumbnail(
                apps: apps,
                size: iconSize,
                accent: accent,
                folderID: inFolder ? nil : folder.id,
                hiddenAppID: hiddenApp
            )
        }
    }

}

private struct SelectionHighlight: View {
    let store: DeckStore
    let radius: CGFloat
    @State private var previousLightFill: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let sample = store.backdropBrightness(at: geometry.frame(in: .named("deckRoot")))
            // A small dead band keeps animated wallpapers from flipping the tint repeatedly.
            let threshold = previousLightFill.map { $0 ? 0.44 : 0.36 } ?? 0.40
            let light = sample.mean < threshold
            let opacity = light ? 0.15 + 0.18 * sample.mean : 0.42 - 0.18 * sample.mean
            let tint = Color(white: light ? 0.96 : 0.06)
                .opacity(opacity + min(0.10, sample.spread * 0.25))
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(tint)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: tint)
                .onChange(of: light, initial: true) { _, value in previousLightFill = value }
        }
    }
}

/// Paged clicks are routed by the window. Build their menus on demand instead
/// of observing the layout and allocating menu trees for every offscreen tile.
private struct TileMenu: ViewModifier {
    let item: DeckItem
    let pageIndex: Int
    let pageCount: Int
    let store: DeckStore

    func body(content: Content) -> some View {
        if #available(macOS 14.4, *), store.isPaged {
            content
        } else {
            content.contextMenu {
                DeckItemMenu(item: item, pageIndex: pageIndex, pageCount: pageCount, store: store)
            }
        }
    }
}

struct DeckItemMenu: View {
    let item: DeckItem
    let pageIndex: Int
    let pageCount: Int
    let store: DeckStore

    var body: some View {
        switch item {
        case .app(let app):
            Button("Open") { store.activate(item) }
            Button("Show in Finder") {
                store.dismissForLaunch?()
                NSWorkspace.shared.activateFileViewerSelecting([app.url])
            }
            if store.hiddenIDs.contains(app.id) {
                Button("Show in launcher") { store.setHidden(false, appID: app.id) }
            } else {
                Button("Hide app") { store.setHidden(true, appID: app.id) }
            }
            Divider()
            if store.arrangement.folders.contains(where: { $0.appIDs.contains(app.id) }) {
                Button("Move out of folder") { store.moveOutOfFolder(app.id) }
            }
            Button("New folder with this app") { store.createFolder(containing: app.id) }
            let availableFolders = store.arrangement.folders.filter { !$0.appIDs.contains(app.id) }
            if !availableFolders.isEmpty {
                Menu("Move to folder") {
                    ForEach(availableFolders) { folder in
                        Button(folder.name) { store.moveToFolder(app.id, folderID: folder.id) }
                    }
                }
            }
        case .folder(let folder, _):
            Button("Open folder") { store.openFolderID = folder.id }
            Button("Ungroup folder") { store.dissolveFolder(folder.id) }
        }

        if store.canArrange && store.openFolderID == nil && pageCount > 1 {
            Menu("Move to page") {
                ForEach(Array((0..<pageCount).filter { $0 != pageIndex }), id: \.self) { page in
                    Button("Page \(page + 1)") { store.moveToPage(item.id, page: page) }
                }
            }
        }
    }
}
