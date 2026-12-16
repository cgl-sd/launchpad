import AppKit
import Observation
import SwiftUI

/// Drives in-app icon dragging, live 2D reflow previews, folder merge dwell,
/// cross-page edge turning, and spring settle animations into target slots.
@MainActor @Observable
final class DeckDragSession {
    enum Phase: Equatable {
        case idle
        case dragging
        case settling
    }

    private(set) var phase: Phase = .idle
    private(set) var item: DeckItem?
    private(set) var inFolder = false
    private(set) var originPage = 0
    private(set) var originSlot = 0
    private(set) var iconSize: CGFloat = 79

    /// Pointer and grab offset in the root `"deckRoot"` coordinate space.
    var pointer: CGPoint = .zero
    private(set) var grabOffset: CGPoint = .zero

    /// Live preview placement on the home grid or inside an open folder.
    private(set) var previewPage = 0
    private(set) var previewSlot: Int?
    private(set) var previewFolderSlot: Int?
    private(set) var isOutsideFolder = false

    /// Confirmed merge target (after hover dwell) and current edge direction (-1 / 0 / 1).
    private(set) var mergeTargetID: String?
    private(set) var edgeDirection = 0

    /// Settling flight parameters when the user releases the icon.
    var settlePosition: CGPoint?
    var settleSize: CGFloat?
    var settleOpacity: CGFloat = 1
    private(set) var hiddenItemID: String?
    private(set) var hiddenMiniFolderID: String?
    private(set) var hiddenMiniAppID: String?

    /// Layout frames reported in `"deckRoot"` coordinates by the active grid and folder tray.
    var rootSize: CGSize = .zero
    var homeGridFrame: CGRect = .zero
    var homeMetrics: DeckGridMetrics?
    var folderGridFrame: CGRect = .zero
    var folderTrayFrame: CGRect = .zero
    var folderMetrics: DeckGridMetrics?

    @ObservationIgnored private var candidateMergeID: String?
    @ObservationIgnored private var pendingInsertion: (page: Int, slot: Int)?
    @ObservationIgnored private var insertionDistance: CGFloat = .infinity
    @ObservationIgnored private var insertionTask: Task<Void, Never>?
    @ObservationIgnored private var mergeTask: Task<Void, Never>?
    @ObservationIgnored private var edgeTask: Task<Void, Never>?
    @ObservationIgnored private var settleTask: Task<Void, Never>?

    var isActive: Bool { phase != .idle }
    var isDragging: Bool { phase == .dragging }
    var sourceID: String? { item?.id }

    var floatingCenter: CGPoint {
        if phase == .settling, let settlePosition {
            return settlePosition
        }
        return CGPoint(x: pointer.x + grabOffset.x, y: pointer.y + grabOffset.y)
    }

    var floatingSize: CGFloat {
        if phase == .settling, let settleSize {
            return settleSize
        }
        return iconSize
    }

    var floatingScale: CGFloat {
        if phase == .settling { return 1.0 }
        if mergeTargetID != nil { return 0.86 }
        if isOutsideFolder { return 1.02 }
        return 1.08
    }

    func begin(
        item: DeckItem,
        inFolder: Bool,
        page: Int,
        slot: Int,
        iconCenter: CGPoint,
        pointer: CGPoint,
        iconSize: CGFloat
    ) {
        cancelTasks()
        self.phase = .dragging
        self.item = item
        self.inFolder = inFolder
        self.originPage = page
        self.originSlot = slot
        self.iconSize = iconSize
        self.pointer = pointer
        self.grabOffset = CGPoint(x: iconCenter.x - pointer.x, y: iconCenter.y - pointer.y)
        self.previewPage = page
        self.previewSlot = inFolder ? nil : slot
        self.previewFolderSlot = inFolder ? slot : nil
        self.isOutsideFolder = false
        self.mergeTargetID = nil
        self.candidateMergeID = nil
        self.edgeDirection = 0
        self.settlePosition = nil
        self.settleSize = nil
        self.settleOpacity = 1
        self.hiddenItemID = item.id
        self.hiddenMiniFolderID = nil
        self.hiddenMiniAppID = nil
    }

    func updatePointer(_ point: CGPoint, store: DeckStore) {
        guard phase == .dragging, let item else { return }
        pointer = point
        let center = CGPoint(x: point.x + grabOffset.x, y: point.y + grabOffset.y)

        if inFolder {
            updateFolderDrag(center: center, store: store)
        } else {
            updateHomeDrag(center: center, item: item, store: store)
        }
    }

    func end(store: DeckStore, reduceMotion: Bool) {
        guard phase == .dragging, let item else { return }
        let insertion = pendingInsertion
        cancelHoverTasks()
        if let insertion {
            previewPage = insertion.page
            previewSlot = insertion.slot
        }

        if inFolder {
            endFolderDrag(item: item, store: store, reduceMotion: reduceMotion)
        } else {
            endHomeDrag(item: item, store: store, reduceMotion: reduceMotion)
        }
        candidateMergeID = nil
    }

    func cancel(reduceMotion: Bool) {
        guard phase == .dragging, item != nil else {
            reset()
            return
        }
        cancelHoverTasks()
        let fallbackCenter: CGPoint
        if inFolder, let metrics = folderMetrics {
            fallbackCenter = Self.slotIconCenter(
                slot: originSlot, in: folderGridFrame, metrics: metrics, showNames: true
            )
        } else if let metrics = homeMetrics {
            fallbackCenter = Self.slotIconCenter(
                slot: originSlot, in: homeGridFrame, metrics: metrics, showNames: true
            )
        } else {
            reset()
            return
        }
        settle(to: fallbackCenter, size: iconSize, opacity: 1, reduceMotion: reduceMotion)
    }

    func reset() {
        cancelTasks()
        phase = .idle
        item = nil
        inFolder = false
        originPage = 0
        originSlot = 0
        pointer = .zero
        grabOffset = .zero
        previewPage = 0
        previewSlot = nil
        previewFolderSlot = nil
        isOutsideFolder = false
        mergeTargetID = nil
        candidateMergeID = nil
        edgeDirection = 0
        settlePosition = nil
        settleSize = nil
        settleOpacity = 1
        hiddenItemID = nil
        hiddenMiniFolderID = nil
        hiddenMiniAppID = nil
    }

    /// Computes exact icon artwork center for a slot index in `"deckRoot"` coordinates.
    static func slotIconCenter(
        slot: Int,
        in gridFrame: CGRect,
        metrics: DeckGridMetrics,
        showNames: Bool
    ) -> CGPoint {
        let col = slot % max(1, metrics.columns)
        let row = slot / max(1, metrics.columns)
        let tileX = gridFrame.minX + CGFloat(col) * metrics.tileWidth
        let tileY = gridFrame.minY + CGFloat(row) * metrics.rowHeight
        let tileHeight = metrics.rowHeight - 5
        let labelHeight: CGFloat = showNames ? 19 : 0
        let contentHeight = metrics.iconSize + (showNames ? 5 + labelHeight : 0)
        let iconTop = tileY + (tileHeight - contentHeight) / 2
        return CGPoint(
            x: tileX + metrics.tileWidth / 2,
            y: iconTop + metrics.iconSize / 2
        )
    }

    /// Computes the ordered items to display on a home page during active drag,
    /// returning `(item, visualSlotIndex, isOverflowing)` for smooth 2D positioning.
    /// Keeps the dragged source tile mounted (hidden by DeckTile) so SwiftUI view
    /// identities remain completely stable throughout the drag.
    func homeVisualLayout(
        for pageItems: ArraySlice<DeckItem>,
        pageIndex: Int,
        capacity: Int
    ) -> [(item: DeckItem, slot: Int, overflow: Bool)] {
        guard phase == .dragging, !inFolder, let sourceID else {
            return pageItems.enumerated().map { ($0.element, $0.offset, false) }
        }
        let sourceEntry = pageItems.enumerated().first(where: { $0.element.id == sourceID })
        let filtered = pageItems.filter { $0.id != sourceID }

        guard previewPage == pageIndex, let slot = previewSlot else {
            if pageIndex == originPage && previewPage != originPage {
                var result = filtered.enumerated().map { ($0.element, $0.offset, false) }
                if let sourceEntry {
                    result.append((sourceEntry.element, sourceEntry.offset, false))
                }
                return result
            }
            return pageItems.enumerated().map { ($0.element, $0.offset, false) }
        }

        let insertion = min(max(0, slot), min(filtered.count, capacity - 1))
        var result: [(DeckItem, Int, Bool)] = []
        result.reserveCapacity(pageItems.count)
        for (index, element) in filtered.enumerated() {
            let visualSlot = index < insertion ? index : index + 1
            result.append((element, visualSlot, visualSlot >= capacity))
        }
        if let sourceEntry {
            result.append((sourceEntry.element, insertion, false))
        }
        return result
    }

    /// Computes the ordered items to display inside an open folder during active drag.
    func folderVisualLayout(
        for folderItems: ArraySlice<DeckItem>
    ) -> [(item: DeckItem, slot: Int, overflow: Bool)] {
        guard phase == .dragging, inFolder, let sourceID else {
            return folderItems.enumerated().map { ($0.element, $0.offset, false) }
        }
        let sourceEntry = folderItems.enumerated().first(where: { $0.element.id == sourceID })
        let filtered = folderItems.filter { $0.id != sourceID }
        guard !isOutsideFolder, let slot = previewFolderSlot else {
            var result = filtered.enumerated().map { ($0.element, $0.offset, false) }
            if let sourceEntry {
                result.append((sourceEntry.element, sourceEntry.offset, false))
            }
            return result
        }
        let insertion = min(max(0, slot), filtered.count)
        var result = filtered.enumerated().map { index, element in
            (element, index < insertion ? index : index + 1, false)
        }
        if let sourceEntry {
            result.append((sourceEntry.element, insertion, false))
        }
        return result
    }

    // MARK: - Private Home Drag Hit Testing

    private func updateHomeDrag(center: CGPoint, item: DeckItem, store: DeckStore) {
        let edgeMargin: CGFloat = 38
        let newEdge: Int
        if store.isPaged && rootSize.width > 120 {
            if pointer.x <= edgeMargin {
                newEdge = -1
            } else if pointer.x >= rootSize.width - edgeMargin {
                newEdge = 1
            } else {
                newEdge = 0
            }
        } else {
            newEdge = 0
        }

        updateEdgeTurn(direction: newEdge, store: store)
        if newEdge != 0 {
            clearInsertion()
            clearMergeCandidate()
            return
        }

        guard let metrics = homeMetrics, homeGridFrame.width > 0 else { return }
        let items = store.homeItems
        let ranges = store.pageRanges(for: items, capacity: metrics.capacity, home: true)
        let page = min(max(0, store.page), ranges.count - 1 + (store.pendingPage ? 1 : 0))
        let slice = ranges.indices.contains(page) ? items[ranges[page]] : items[0..<0]
        let count = slice.count - (slice.contains { $0.id == item.id } ? 1 : 0)
        let maxSlot = min(count, metrics.capacity - 1)
        let layout = homeVisualLayout(for: slice, pageIndex: page, capacity: metrics.capacity)

        // Use the visual center of the dragged icon, independent of its scale,
        // grab point and label. A candidate stays put while we approach it.
        let first = Self.slotIconCenter(
            slot: 0, in: homeGridFrame, metrics: metrics, showNames: store.options.showNames
        )
        let x = (center.x - first.x) / metrics.tileWidth
        let y = (center.y - first.y) / metrics.rowHeight
        let col = min(max(0, Int(x.rounded())), metrics.columns - 1)
        let row = min(max(0, Int(y.rounded())), metrics.rows - 1)
        let slot = row * metrics.columns + col
        let dx = (x - CGFloat(col)) * metrics.tileWidth
        let dy = (y - CGFloat(row)) * metrics.rowHeight
        let distance = hypot(dx, dy)
        let target = layout.first { $0.slot == slot && $0.item.id != item.id && !$0.overflow }
        let pitch = min(metrics.tileWidth, metrics.rowHeight)
        let radius = min(metrics.iconSize * 0.64, pitch * 0.43)

        if case .app = item, let target {
            // A small exit band absorbs hand tremor once the halo is visible.
            let limit = mergeTargetID == target.item.id ? min(radius + 6, pitch * 0.48) : radius
            if distance <= limit {
                clearInsertion()
                scheduleMerge(targetID: target.item.id)
                return
            }
        }
        clearMergeCandidate()

        // Between icons reserve an insertion gap. The destination is the
        // touched slot on this page, or its near/far side on a new page.
        let entering = previewPage != page || previewSlot == nil
        let after = entering && target != nil && dx > 0
        let insertion = min(slot + (after ? 1 : 0), maxSlot)
        scheduleInsertion(page: page, slot: insertion, distance: distance)
    }

    private func scheduleInsertion(page: Int, slot: Int, distance: CGFloat) {
        if previewPage == page && previewSlot == slot {
            clearInsertion()
            return
        }
        // Restart the dwell only on meaningful progress toward the center.
        // A slow approach must not push the intended merge target away.
        if pendingInsertion?.page == page, pendingInsertion?.slot == slot,
           distance >= insertionDistance - 2 { return }
        clearInsertion()
        pendingInsertion = (page, slot)
        insertionDistance = distance
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(180))
        insertionTask = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard let self, !Task.isCancelled, self.isDragging else { return }
            self.pendingInsertion = nil
            self.previewPage = page
            self.previewSlot = slot
        }
    }

    private func clearInsertion() {
        insertionTask?.cancel()
        insertionTask = nil
        pendingInsertion = nil
    }

    private func scheduleMerge(targetID: String) {
        guard candidateMergeID != targetID else { return }
        clearMergeCandidate()
        candidateMergeID = targetID
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(65))
        mergeTask = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard let self, !Task.isCancelled, self.phase == .dragging,
                  self.candidateMergeID == targetID else { return }
            withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                self.mergeTargetID = targetID
            }
        }
    }

    private func clearMergeCandidate() {
        mergeTask?.cancel()
        mergeTask = nil
        candidateMergeID = nil
        if mergeTargetID != nil {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                mergeTargetID = nil
            }
        }
    }

    private func updateEdgeTurn(direction: Int, store: DeckStore) {
        guard direction != 0, store.canTurnDuringDrag(direction) else {
            if edgeDirection != 0 || edgeTask != nil {
                edgeTask?.cancel()
                edgeTask = nil
                edgeDirection = 0
            }
            return
        }
        if edgeDirection == direction && edgeTask != nil { return }
        edgeTask?.cancel()
        edgeDirection = direction
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(400))
        edgeTask = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard let self, !Task.isCancelled, self.phase == .dragging else { return }
            self.edgeTask = nil
            self.edgeDirection = 0
            guard store.canTurnDuringDrag(direction) else { return }
            let destination = store.currentPage + direction
            if destination == store.pageCount {
                store.enablePendingPage()
            }
            store.setPage(destination)
            self.previewPage = destination
            self.previewSlot = nil
        }
    }

    // MARK: - Private Folder Drag Hit Testing

    private func updateFolderDrag(center: CGPoint, store: DeckStore) {
        let paddedTray = folderTrayFrame.insetBy(dx: -24, dy: -24)
        let outside = folderTrayFrame.width > 0 && !paddedTray.contains(center)
        if isOutsideFolder != outside {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                isOutsideFolder = outside
            }
        }
        guard !outside, let metrics = folderMetrics, store.isBrowsingFolder else { return }
        let filteredCount = max(0, store.activeRanges[store.currentPage].count - 1)
        let localX = center.x - folderGridFrame.minX
        let localY = center.y - folderGridFrame.minY
        let col = min(max(0, Int(floor(localX / max(1, metrics.tileWidth)))), metrics.columns - 1)
        let row = min(max(0, Int(floor(localY / max(1, metrics.rowHeight)))), metrics.rows - 1)
        let targetSlot = min(max(0, row * metrics.columns + col), filteredCount)
        if previewFolderSlot != targetSlot {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                previewFolderSlot = targetSlot
            }
        }
    }

    // MARK: - Release & Spring Settle

    private func endHomeDrag(item: DeckItem, store: DeckStore, reduceMotion: Bool) {
        guard let metrics = homeMetrics else {
            store.finishPendingPageIfUnused()
            reset()
            return
        }

        // 1. Merge onto target app or existing folder (including confident quick drops on center).
        let pendingMergeID = mergeTargetID ?? candidateMergeID
        if let targetID = pendingMergeID,
           let targetItem = store.homeItems.first(where: { $0.id == targetID }) {
            let miniIndex: Int
            let resultingFolderID: String
            switch targetItem {
            case .app(let targetApp):
                miniIndex = 1
                resultingFolderID = store.createFolderReturningID(containing: item.id, nextTo: targetApp.id, open: false)
            case .folder(let existing, let apps):
                miniIndex = apps.count
                resultingFolderID = existing.id
                store.moveToFolder(item.id, folderID: existing.id)
            }

            mergeTargetID = nil
            store.finishPendingPageIfUnused()

            // Removing the source can shift the folder, even to another row.
            let ranges = store.activeRanges
            let page = store.currentPage
            guard ranges.indices.contains(page),
                  let slot = store.homeItems[ranges[page]].firstIndex(where: { $0.id == resultingFolderID }) else {
                reset()
                return
            }
            let folderCenter = Self.slotIconCenter(
                slot: slot - ranges[page].lowerBound, in: homeGridFrame, metrics: metrics, showNames: store.options.showNames
            )
            let folderRect = CGRect(
                x: folderCenter.x - metrics.iconSize / 2,
                y: folderCenter.y - metrics.iconSize / 2,
                width: metrics.iconSize,
                height: metrics.iconSize
            )

            if miniIndex < FolderThumbnail.capacity {
                let miniRect = FolderThumbnail.miniatureRect(at: miniIndex, in: folderRect)
                hiddenMiniFolderID = resultingFolderID
                hiddenMiniAppID = item.id
                settle(
                    to: CGPoint(x: miniRect.midX, y: miniRect.midY),
                    size: miniRect.width,
                    opacity: 1,
                    reduceMotion: reduceMotion
                )
            } else {
                settle(
                    to: folderCenter,
                    size: metrics.iconSize * 0.25,
                    opacity: 0,
                    reduceMotion: reduceMotion
                )
            }
            return
        }

        // Only a completed edge dwell changes the destination page.
        let destinationPage = store.currentPage

        let targetSlot = (previewPage == destinationPage ? previewSlot : nil)
        let finalSlot = store.commitHomeDrag(item.id, toPage: destinationPage, slot: targetSlot)
        store.finishPendingPageIfUnused()

        let destinationCenter = Self.slotIconCenter(
            slot: finalSlot,
            in: homeGridFrame,
            metrics: metrics,
            showNames: store.options.showNames
        )
        settle(to: destinationCenter, size: metrics.iconSize, opacity: 1, reduceMotion: reduceMotion)
    }

    private func endFolderDrag(item: DeckItem, store: DeckStore, reduceMotion: Bool) {
        if isOutsideFolder {
            store.moveOutOfFolder(item.id)
            store.openFolderID = nil
            settle(to: floatingCenter, size: iconSize, opacity: 0, reduceMotion: reduceMotion)
            return
        }
        guard let folder = store.openFolder, let metrics = folderMetrics else {
            reset()
            return
        }
        let targetSlot = previewFolderSlot ?? originSlot
        guard let finalSlot = store.commitFolderDrag(item.id, in: folder.id, toSlot: targetSlot) else {
            reset()
            return
        }
        let destinationCenter = Self.slotIconCenter(
            slot: finalSlot,
            in: folderGridFrame,
            metrics: metrics,
            showNames: store.options.showNames
        )
        settle(to: destinationCenter, size: metrics.iconSize, opacity: 1, reduceMotion: reduceMotion)
    }

    private func settle(to target: CGPoint, size: CGFloat, opacity: CGFloat, reduceMotion: Bool) {
        let startCenter = floatingCenter
        let startSize = floatingSize
        settlePosition = startCenter
        settleSize = startSize
        settleOpacity = 1
        phase = .settling

        if reduceMotion {
            reset()
            return
        }

        // Start the timeout with the animation, before the next layout pass.
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(270))
        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
            settlePosition = target
            settleSize = size
            settleOpacity = opacity
        }
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard let self, !Task.isCancelled, self.phase == .settling else { return }
            self.reset()
        }
    }

    private func cancelHoverTasks() {
        clearInsertion()
        mergeTask?.cancel()
        mergeTask = nil
        edgeTask?.cancel()
        edgeTask = nil
        edgeDirection = 0
    }

    private func cancelTasks() {
        cancelHoverTasks()
        settleTask?.cancel()
        settleTask = nil
    }
}
