import SwiftUI

@MainActor
struct FolderTrayLayout {
    let trayRect: CGRect
    let titleCenter: CGPoint
    let gridFrame: CGRect
    let metrics: DeckGridMetrics
    let hasPagination: Bool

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
        let hasPagination = memberCount > metrics.capacity
        let paginationHeight: CGFloat = hasPagination ? 37 : 0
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
        self.hasPagination = hasPagination
    }

    func iconRect(at index: Int, showNames: Bool) -> CGRect {
        let center = DeckDragSession.slotIconCenter(
            slot: index, in: gridFrame, metrics: metrics, showNames: showNames
        )
        let side = metrics.iconSize
        return CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }

    func labelCenter(at index: Int, showNames: Bool) -> CGPoint {
        let icon = iconRect(at: index, showNames: showNames)
        return CGPoint(x: icon.midX, y: icon.maxY + 5 + 8 + 7)
    }
}

/// Single-instance morphing folder overlay. Interpolates one `FolderGlassSurface`,
/// the folder title, and each app icon directly between the thumbnail's 3x3 cells
/// and the centered expanded tray, then swaps seamlessly into the interactive grid.
struct DeckFolderMorphLayer: View, Animatable {
    let folder: AppFolder
    let sourceRect: CGRect
    let available: CGSize
    let store: DeckStore
    let accent: Color
    var progress: CGFloat
    let isInteractive: Bool

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let members = store.items(in: folder)
        let layout = FolderTrayLayout(memberCount: members.count, available: available, store: store)
        let t = progress
        let clamped = min(max(t, 0), 1)
        let trayRect = lerpRect(sourceRect, layout.trayRect, t)
        let radius = lerp(sourceRect.width * 0.23, 28, clamped)
        let titleGapAboveTray = lerp(18, layout.trayRect.minY - layout.titleCenter.y, clamped)
        let titlePoint = CGPoint(
            x: lerp(sourceRect.midX, layout.titleCenter.x, t),
            y: trayRect.minY - titleGapAboveTray
        )
        let titleScale = lerp(14.0 / 26.0, 1.0, clamped)
        let titleOpacity = max(0, min(1, (clamped - 0.08) / 0.32))
        let settled = isInteractive && t >= 0.992

        ZStack(alignment: .topLeading) {
            // Single morphing glass container.
            FolderGlassSurface(radius: radius)
                .frame(width: max(1, trayRect.width), height: max(1, trayRect.height))
                .position(x: trayRect.midX, y: trayRect.midY)

            if settled {
                // Interactive folder title.
                FolderNameField(folder: folder, store: store)
                    .font(.system(size: 26, weight: .medium))
                    .frame(width: min(layout.trayRect.width, 420), height: 35)
                    .position(layout.titleCenter)
                    .onAppear {
                        let w = min(layout.trayRect.width, 420)
                        store.folderTitleFrame = CGRect(
                            x: layout.titleCenter.x - w / 2,
                            y: layout.titleCenter.y - 22,
                            width: w,
                            height: 44
                        )
                    }
                    .onDisappear { store.folderTitleFrame = .zero }

                // Interactive folder grid aligned pixel-for-pixel with the morph target.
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
                    if layout.hasPagination {
                        DeckPagination(store: store)
                            .frame(height: 37)
                    }
                }
                .padding(.vertical, 17.5)
                .frame(width: layout.trayRect.width, height: layout.trayRect.height, alignment: .top)
                .position(x: layout.trayRect.midX, y: layout.trayRect.midY)
            } else {
                // Smoothly rising & scaling title anchored cleanly above the morphing tray.
                Text(folder.name)
                    .font(.system(size: 26, weight: .medium))
                    .lineLimit(1)
                    .scaleEffect(titleScale)
                    .position(titlePoint)
                    .opacity(titleOpacity)
                    .allowsHitTesting(false)

                // Morphing icons clipped to the expanding/contracting glass tray.
                morphingIcons(members: members, layout: layout, t: t, clamped: clamped)
                    .mask {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .frame(width: max(1, trayRect.width), height: max(1, trayRect.height))
                            .position(x: trayRect.midX, y: trayRect.midY)
                    }
                    .allowsHitTesting(false)
            }
        }
        .frame(width: available.width, height: available.height, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(folder.name)
    }

    @ViewBuilder
    private func morphingIcons(
        members: [DeckItem],
        layout: FolderTrayLayout,
        t: CGFloat,
        clamped: CGFloat
    ) -> some View {
        let visibleMembers = Array(members.prefix(layout.metrics.capacity))
        let labelOpacity = max(0, min(1, (clamped - 0.68) / 0.28))
        let extraOpacity = max(0, min(1, (clamped - 0.35) / 0.50))

        ZStack(alignment: .topLeading) {
            ForEach(Array(visibleMembers.enumerated()), id: \.element.id) { index, item in
                if case .app(let app) = item {
                    let destination = layout.iconRect(at: index, showNames: store.options.showNames)
                    let origin: CGRect = index < FolderThumbnail.capacity
                        ? FolderThumbnail.miniatureRect(at: index, in: sourceRect)
                        : CGRect(
                            x: sourceRect.midX - 10,
                            y: sourceRect.midY - 10,
                            width: 20,
                            height: 20
                        )
                    let rect = lerpRect(origin, destination, t)
                    let iconAlpha: CGFloat = index < FolderThumbnail.capacity ? 1 : extraOpacity

                    AppIconView(app: app, miniature: false)
                        .frame(width: max(1, rect.width), height: max(1, rect.height))
                        .position(x: rect.midX, y: rect.midY)
                        .opacity(iconAlpha)

                    if store.options.showNames && labelOpacity > 0.01 {
                        let labelPos = layout.labelCenter(at: index, showNames: true)
                        Text(store.displayName(for: item))
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(width: layout.metrics.tileWidth - 12)
                            .position(
                                x: rect.midX,
                                y: lerp(rect.maxY + 8, labelPos.y, clamped)
                            )
                            .opacity(labelOpacity * iconAlpha)
                    }
                }
            }
        }
    }

    private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
        a + (b - a) * t
    }

    private func lerpRect(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(
            x: lerp(a.minX, b.minX, t),
            y: lerp(a.minY, b.minY, t),
            width: lerp(a.width, b.width, t),
            height: lerp(a.height, b.height, t)
        )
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
            let duplicate = store.folderNameTaken(name, excluding: folder.id)
            // Measure the draft with the same font so the editor stays centered
            // as it grows. Long names scroll inside the title's width.
            Text(name.isEmpty ? " " : name)
                .lineLimit(1)
                .hidden()
                .frame(minWidth: 36)
                .padding(.horizontal, 3)
                .overlay {
                    WhiteCursorTextField(
                        placeholder: "", text: $name, isFocused: $focused,
                        onSubmit: { if !duplicate { commit() } },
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
                    if duplicate {
                        Text("This folder name is already in use.")
                            .font(.system(size: 12, weight: .medium))
                            .fixedSize()
                            .offset(y: 19)
                    }
                }
                .onAppear { store.isRenamingFolder = true }
                .onDisappear { store.isRenamingFolder = false }
                .onChange(of: focused) { _, value in
                    if !value { commit() }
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
            .onAppear {
                if store.renameOnOpen == folder.id {
                    store.renameOnOpen = nil
                    name = folder.name
                    focused = true
                    editing = true
                }
            }
        }
    }

    private func commit() {
        guard editing else { return }
        store.renameFolder(folder.id, to: name)
        editing = false
    }
}
