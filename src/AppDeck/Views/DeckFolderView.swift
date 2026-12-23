import SwiftUI

@MainActor
struct FolderTrayLayout {
    let trayRect: CGRect
    let titleCenter: CGPoint
    let gridFrame: CGRect
    let metrics: DeckGridMetrics
    let pageCount: Int

    init(memberCount: Int, available: CGSize, store: DeckStore) {
        let width = min(1450, max(1, available.width * 0.875))
        let icon = store.options.density.iconSize * store.options.iconScaleValue
        let rowHeight = icon + 37
        let columns = min(store.homeColumns, max(1, Int(width / (icon + 18))))
        let maxRows = max(1, min(4, Int((available.height - 136) / rowHeight)))
        let rows = min(maxRows, max(1, (memberCount + columns - 1) / columns))
        let gridHeight = CGFloat(rows) * rowHeight
        let metrics = DeckGridMetrics(
            size: CGSize(width: width, height: gridHeight),
            iconSize: icon, columnWidth: 112, folder: true,
            preferredColumns: columns, preferredRows: rows
        )
        pageCount = max(1, (memberCount + metrics.capacity - 1) / metrics.capacity)
        let paginationHeight: CGFloat = pageCount > 1 ? 37 : 0
        let trayHeight = gridHeight + paginationHeight + 35
        let titleHeight: CGFloat = 35
        let titleGap: CGFloat = 28
        let totalHeight = titleHeight + titleGap + trayHeight
        let topY = (available.height - totalHeight) / 2
        let trayRect = CGRect(
            x: (available.width - width) / 2,
            y: topY + titleHeight + titleGap,
            width: width,
            height: trayHeight
        )
        self.trayRect = trayRect
        self.titleCenter = CGPoint(x: available.width / 2, y: topY + titleHeight / 2)
        self.gridFrame = CGRect(
            x: trayRect.minX - 1,
            y: trayRect.minY + 17.5,
            width: width,
            height: gridHeight
        )
        self.metrics = metrics
    }
}

/// Centered glass folder tray with its title, pageable grid and pagination.
/// The surrounding transition animates opacity and scale in `DeckView`.
struct DeckFolderPanel: View {
    let folder: AppFolder
    let available: CGSize
    let store: DeckStore
    let accent: Color

    var body: some View {
        let members = store.items(in: folder)
        let layout = FolderTrayLayout(memberCount: members.count, available: available, store: store)

        ZStack(alignment: .topLeading) {
            FolderGlassSurface(radius: 28)
                .frame(width: max(1, layout.trayRect.width), height: max(1, layout.trayRect.height))
                .position(x: layout.trayRect.midX, y: layout.trayRect.midY)

            FolderNameField(folder: folder, store: store)
                .font(.system(size: 26, weight: .medium))
                .frame(width: min(layout.trayRect.width, 420), height: 35)
                // Measure before position expands the view to the full panel.
                .background {
                    GeometryReader { geometry in
                        let frame = geometry.frame(in: .named("deckRoot"))
                        let hitFrame = frame.insetBy(dx: -4, dy: -6)
                        Color.clear
                            .onAppear { store.folderTitleFrame = hitFrame }
                            .onChange(of: frame) { _, _ in store.folderTitleFrame = hitFrame }
                    }
                }
                .onDisappear { store.folderTitleFrame = .zero }
                .position(layout.titleCenter)

            VStack(spacing: 0) {
                DeckGrid(
                    store: store,
                    metrics: layout.metrics,
                    accent: accent,
                    folderItems: members,
                    folderTrayFrame: layout.trayRect
                )
                .frame(width: layout.trayRect.width, height: layout.gridFrame.height)
                .offset(x: -1)
                if layout.pageCount > 1 {
                    DeckPagination(store: store, folderPageCount: layout.pageCount)
                        .frame(height: 37)
                }
            }
            .padding(.vertical, 17.5)
            .frame(width: layout.trayRect.width, height: layout.trayRect.height, alignment: .top)
            .position(x: layout.trayRect.midX, y: layout.trayRect.midY)
        }
        .frame(width: available.width, height: available.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(folder.name)
    }
}

private struct FolderNameField: View {
    let folder: AppFolder
    let store: DeckStore
    @State private var editing = false
    @State private var name = ""
    @State private var focused = false

    var body: some View {
        if editing {
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let duplicate = store.folderNameTaken(trimmedName, excluding: folder.id)
            let errorMessage: String? = trimmedName.isEmpty
                ? "文件夹名称不能为空。"
                : (duplicate ? String(localized: "This folder name is already in use.") : nil)
            // Measure the draft with the same font so the editor stays centered
            // as it grows. Long names scroll inside the title's width.
            Text(name.isEmpty ? " " : name)
                .lineLimit(1)
                .hidden()
                .frame(minWidth: 36)
                .padding(.horizontal, 3)
                .overlay {
                    DeckTextField(
                        text: $name, isFocused: $focused,
                        onSubmit: { if errorMessage == nil { commit() } },
                        onCancel: { editing = false },
                        fontSize: 24, alignment: .center, selectAllOnFocus: true
                    )
                    .accessibilityLabel("Folder name")
                }
                .font(.system(size: 24))
                .padding(.horizontal, 6)
                .frame(height: 41)
                .background(.white.opacity(0.19), in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .bottom) {
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 12, weight: .medium))
                            .fixedSize()
                            .offset(y: 19)
                    }
                }
                .onAppear { store.isRenamingFolder = true }
                .onDisappear { store.isRenamingFolder = false }
                .onChange(of: focused) { _, value in
                    if !value, !commit() {
                        // Keep an invalid draft editable instead of silently
                        // dropping it when the user clicks elsewhere.
                        DispatchQueue.main.async { focused = true }
                    }
                }
        } else {
            Button {
                name = folder.name
                focused = true
                editing = true
            } label: {
                Text(folder.name).lineLimit(1)
            }
            .buttonStyle(.plain)
            .help("Rename folder")
        }
    }

    @discardableResult
    private func commit() -> Bool {
        guard editing else { return true }
        guard store.renameFolder(folder.id, to: name) else { return false }
        editing = false
        return true
    }
}
