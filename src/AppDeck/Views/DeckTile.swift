import SwiftUI

struct DeckTile: View {
    let item: DeckItem
    let height: CGFloat
    let iconSize: CGFloat
    let tileWidth: CGFloat
    let inFolder: Bool
    let isSelected: Bool
    let accent: Color
    let store: DeckStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    var body: some View {
        if case .folder = item {
            tile.anchorPreference(key: DeckFolderAnchors.self, value: .bounds) { [item.id: $0] }
        } else {
            tile
        }
    }

    private var tile: some View {
        VStack(spacing: 5) {
            // A plain Button consumes the press before macOS can start an icon drag.
            DeckArtwork(item: item, size: iconSize, accent: accent)
                .frame(width: iconSize, height: iconSize)
                .opacity(mergePreview == nil ? 1 : 0)
                .overlay {
                    if let apps = mergePreview {
                        FolderThumbnail(apps: apps, size: iconSize, accent: accent)
                            .transition(.scale.combined(with: .opacity))
                            .allowsHitTesting(false)
                    }
                }
                .scaleEffect(hovering == .inside ? 1.055 : 1)
                .offset(x: hovering == .before ? 5 : (hovering == .after ? -5 : 0))
                .contentShape(Rectangle())
                .onTapGesture { store.activate(item) }
                .deckDraggable(enabled: store.canArrange) {
                    store.beginDragging(item.id)
                    return DeckDragPayload.provider(for: item.id)
                }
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
                    .offset(y: inFolder ? 8 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height - 5)
        .background(
            isSelected ? accent.opacity(0.12) : .clear,
            in: RoundedRectangle(cornerRadius: 14)
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 14).strokeBorder(accent.opacity(0.52))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: hovering == .before ? .leading : .trailing) {
            if hovering == .before || hovering == .after {
                Capsule()
                    .fill(accent.opacity(0.8))
                    .frame(width: 2, height: min(iconSize, 42))
                    .padding(.horizontal, 4)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(
            of: [DeckDragPayload.type],
            delegate: DeckTileDropDelegate(
                item: item, tileWidth: tileWidth, iconFrame: iconFrame, canMerge: !inFolder, store: store
            )
        )
        .contextMenu { contextMenu }
        .animation(
            reduceMotion ? nil : .snappy(duration: 0.22, extraBounce: 0.16),
            value: hovering
        )
    }

    private var iconFrame: CGRect {
        let labelHeight: CGFloat = store.options.showNames ? 20 : 0
        return CGRect(
            x: (tileWidth - iconSize) / 2,
            y: (height - 5 - iconSize - labelHeight) / 2,
            width: iconSize, height: iconSize
        )
    }

    private var mergePreview: [InstalledApp]? {
        guard hovering == .inside, case .app(let target) = item,
              let source = store.apps.first(where: { $0.id == store.draggingItemID }) else { return nil }
        return [target, source]
    }

    private var hovering: DeckStore.DropPosition? {
        guard let target = store.dropTarget, target.id == item.id else { return nil }
        return target.position
    }

    @ViewBuilder
    private var contextMenu: some View {
        switch item {
        case .app(let app):
            Button("Open") { store.activate(item) }
            Button("Show in Finder") {
                store.dismiss?()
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

        if store.canArrange && store.openFolderID == nil && store.pageCount > 1 {
            Menu("Move to page") {
                ForEach(Array((0..<store.pageCount).filter { $0 != store.currentPage }), id: \.self) { page in
                    Button("Page \(page + 1)") { store.moveToPage(item.id, page: page) }
                }
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func deckDraggable(enabled: Bool, provider: @escaping () -> NSItemProvider) -> some View {
        if enabled {
            onDrag(provider)
        } else {
            self
        }
    }
}
