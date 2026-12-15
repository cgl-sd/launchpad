import SwiftUI
import UniformTypeIdentifiers

struct DeckTile: View {
    let item: DeckItem
    let height: CGFloat
    let isSelected: Bool
    let accent: Color
    let store: DeckStore
    @State private var hovered = false
    @State private var dropTarget = false

    var body: some View {
        Group {
            if !store.canArrange {
                tile
            } else {
                tile
                    .onDrag { NSItemProvider(object: item.id as NSString) }
                    .dropDestination(for: String.self) { ids, point in
                        guard let id = ids.first else { return false }
                        let width = tileWidth
                        let position: DeckStore.DropPosition
                        if point.x < width * 0.26 {
                            position = .before
                        } else if point.x > width * 0.74 {
                            position = .after
                        } else {
                            position = .inside
                        }
                        return store.drop(id, on: item, position: position)
                    } isTargeted: { dropTarget = $0 }
            }
        }
    }

    @State private var tileWidth: CGFloat = 116

    private var tile: some View {
        Button {
            store.activate(item)
        } label: {
            VStack(spacing: 5) {
                artwork
                    .frame(width: iconSize, height: iconSize)
                    .accessibilityHidden(true)
                if store.options.showNames {
                    Text(item.name)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 6)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height - 5)
            .contentShape(Rectangle())
            .background(
                (isSelected || dropTarget ? accent.opacity(0.12) : .white.opacity(hovered ? 0.07 : 0)),
                in: RoundedRectangle(cornerRadius: 14)
            )
            .overlay {
                if isSelected || dropTarget {
                    RoundedRectangle(cornerRadius: 14).strokeBorder(accent.opacity(0.52))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovered = $0 }
        .background {
            GeometryReader { proxy in
                Color.clear.onChange(of: proxy.size.width, initial: true) { _, width in
                    tileWidth = width
                }
            }
        }
        .help(item.name)
        .contextMenu { contextMenu }
    }

    private var iconSize: CGFloat {
        min(store.options.density.iconSize * store.options.iconScaleValue, height - 25)
    }

    @ViewBuilder
    private var artwork: some View {
        switch item {
        case .app(let app):
            Image(nsImage: AppIcons.image(for: app))
                .resizable()
                .aspectRatio(contentMode: .fit)
        case .folder(_, let apps):
            RoundedRectangle(cornerRadius: iconSize * 0.25)
                .fill(accent.opacity(0.12))
                .overlay {
                    RoundedRectangle(cornerRadius: iconSize * 0.25)
                        .strokeBorder(accent.opacity(0.32))
                }
                .overlay {
                    if apps.isEmpty {
                        Image(systemName: "folder").foregroundStyle(accent)
                    } else {
                        let smallIcon = iconSize * 0.30
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(smallIcon), spacing: 3), count: 2), spacing: 3) {
                            ForEach(apps.prefix(4)) { app in
                                Image(nsImage: AppIcons.image(for: app))
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: smallIcon, height: smallIcon)
                            }
                        }
                    }
                }
                .padding(iconSize * 0.075)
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
