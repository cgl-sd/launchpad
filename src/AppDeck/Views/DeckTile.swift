import SwiftUI
import UniformTypeIdentifiers

struct DeckTile: View {
    let item: DeckItem
    let height: CGFloat
    let iconSize: CGFloat
    let tileWidth: CGFloat
    let isSelected: Bool
    let accent: Color
    let store: DeckStore
    @State private var hovering: DeckStore.DropPosition?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    var body: some View {
        if case .folder = item {
            draggableTile.anchorPreference(key: DeckFolderAnchors.self, value: .bounds) { [item.id: $0] }
        } else {
            draggableTile
        }
    }

    private var draggableTile: some View {
        Group {
            if !store.canArrange {
                tile
            } else {
                tile
                    .onDrag {
                        dragProvider()
                    } preview: {
                        artwork.frame(width: iconSize, height: iconSize)
                    }
                    .onDrop(of: [.launchpadItem], delegate: DeckDropDelegate(
                        target: item, width: tileWidth, store: store,
                        reduceMotion: reduceMotion, hovering: $hovering
                    ))
            }
        }
    }

    private func dragProvider() -> NSItemProvider {
        let id = item.id
        store.draggedItemID = id
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.launchpadItem.identifier, visibility: .ownProcess) { completion in
            completion(Data(id.utf8), nil)
            return nil
        }
        return provider
    }

    private var tile: some View {
        Button {
            store.activate(item)
        } label: {
            VStack(spacing: 5) {
                artwork
                    .frame(width: iconSize, height: iconSize)
                    .accessibilityHidden(true)
                    .scaleEffect(reduceMotion ? 1 : ((hovering == .inside || merged) ? 1.11 : 1))
                    .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.60), value: merged)
                if store.options.showNames {
                    Text(item.name)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 6)
                }
            }
            .offset(x: reduceMotion ? 0 : nudgedDistance)
            .frame(maxWidth: .infinity)
            .frame(height: height - 5)
            .contentShape(Rectangle())
            .background(
                (isSelected || hovering == .inside ? accent.opacity(0.12) : .clear),
                in: RoundedRectangle(cornerRadius: 14)
            )
            .overlay {
                if isSelected || hovering == .inside {
                    RoundedRectangle(cornerRadius: 14).strokeBorder(accent.opacity(0.52))
                }
            }
            .overlay(alignment: hovering == .before ? .leading : .trailing) {
                if hovering == .before || hovering == .after {
                    Capsule()
                        .fill(accent.opacity(0.8))
                        .frame(width: 2, height: min(iconSize, 42))
                        .padding(.horizontal, 4)
                        .transition(.opacity)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu { contextMenu }
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.65), value: hovering)
    }

    private var merged: Bool {
        if case .folder = item { return store.highlightedFolderID == item.id }
        return false
    }

    private var nudgedDistance: CGFloat {
        switch hovering {
        case .before: 8
        case .after: -8
        case .inside, nil: 0
        }
    }

    @ViewBuilder
    private var artwork: some View {
        switch item {
        case .app(let app):
            AppIconView(app: app)
        case .folder(_, let apps):
            FolderThumbnail(apps: apps, size: iconSize, accent: accent)
        }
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
