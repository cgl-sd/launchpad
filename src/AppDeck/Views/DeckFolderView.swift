import SwiftUI

struct DeckFolderAnchors: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newer in newer })
    }
}

struct DeckFolderView: View {
    let folder: AppFolder
    let store: DeckStore
    let accent: Color
    let available: CGSize

    var body: some View {
        let width = min(1450, max(1, available.width * 0.875))
        let gridWidth = max(1, width - 32)
        let count = store.items.count
        let icon = store.options.density.iconSize * store.options.iconScaleValue
        let rowHeight = icon + 37
        let columns = min(store.homeColumns, max(1, Int(gridWidth / (icon + 18))))
        let maxRows = max(1, min(4, Int((available.height - 136) / rowHeight)))
        let rows = min(maxRows, max(1, (count + columns - 1) / columns))
        let gridHeight = CGFloat(rows) * rowHeight
        let metrics = DeckGridMetrics(
            size: CGSize(width: gridWidth, height: gridHeight),
            iconSize: icon, columnWidth: 112, folder: true,
            preferredColumns: columns, preferredRows: rows
        )

        VStack(spacing: 16) {
            FolderNameField(folder: folder, store: store)
                .font(.system(size: 24, weight: .medium))
                .frame(height: 35)

            VStack(spacing: 0) {
                DeckGrid(store: store, metrics: metrics, accent: accent, folder: true)
                    .frame(height: gridHeight)
                if count > metrics.capacity {
                    DeckPagination(store: store)
                        .frame(height: 37)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 17.5)
            .background {
                DeckGlassSurface(radius: 28)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: width)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(folder.name)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(DeckPointerLayout.coordinateSpace))
        } action: { frame in
            store.folderPanel = frame
        }
    }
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
                .frame(maxWidth: 280)
                .focused($focused)
                .onAppear {
                    focused = true
                    store.isRenamingFolder = true
                }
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
                Text(folder.name).lineLimit(1)
            }
            .buttonStyle(.plain)
            .help("Rename folder")
        }
    }

    private func commit() {
        guard editing else { return }
        store.renameFolder(folder.id, to: name)
        editing = false
    }
}
