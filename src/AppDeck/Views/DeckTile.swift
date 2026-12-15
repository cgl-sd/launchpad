import SwiftUI

struct DeckTile: View {
    let item: DeckItem
    let height: CGFloat
    let iconSize: CGFloat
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
            Button {
                store.activate(item)
            } label: {
                DeckArtwork(item: item, size: iconSize, accent: accent)
                    .frame(width: iconSize, height: iconSize)
                    .contentShape(Rectangle())
                    .scaleEffect(reduceMotion ? 1 : ((hovering == .inside || merged) ? 1.11 : 1))
                    .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.60), value: merged)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.name)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            if store.options.showNames {
                Text(item.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 6)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .offset(x: reduceMotion ? 0 : nudgedDistance)
        .frame(maxWidth: .infinity)
        .frame(height: height - 5)
        .background(
            (isSelected || hovering == .inside ? accent.opacity(0.12) : .clear),
            in: RoundedRectangle(cornerRadius: 14)
        )
        .overlay {
            if isSelected || hovering == .inside {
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
        .contextMenu { contextMenu }
        .opacity(store.dragSourceID == item.id ? 0.28 : 1)
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.65), value: hovering)
    }

    private var hovering: DeckStore.DropPosition? {
        guard let target = store.pointerDropTarget, target.id == item.id else { return nil }
        return target.position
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
