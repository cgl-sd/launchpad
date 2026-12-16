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
            updateFolderDrag(center: center, item: item, store: store)
        } else {
            updateHomeDrag(center: center, item: item, store: store)
        }
    }

    func end(store: DeckStore, reduceMotion: Bool) {
        guard phase == .dragging, let item else { return }
        let savedCandidate = candidateMergeID
        cancelHoverTasks()
        candidateMergeID = savedCandidate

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

        guard mergeTargetID == nil, previewPage == pageIndex, let slot = previewSlot else {
            if pageIndex == originPage && mergeTargetID == nil && previewPage != originPage {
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
            clearMergeCandidate()
            return
        }

        guard let metrics = homeMetrics, homeGridFrame.width > 0 else { return }
        let page = store.currentPage
        let ranges = store.activeRanges
        let pageItems: [DeckItem] = ranges.indices.contains(page)
            ? Array(store.homeItems[ranges[page]])
            : []
        let filtered = pageItems.filter { $0.id != item.id }
        let maxSlot = min(filtered.count, metrics.capacity - 1)

        // Compute exact icon-rect overlap ratio against every visible neighbor on this page.
        let layout = homeVisualLayout(for: pageItems[...], pageIndex: page, capacity: metrics.capacity)
        let iconSide = metrics.iconSize
        let iconArea = max(1, iconSide * iconSide)
        let dragRect = CGRect(
            x: center.x - iconSide / 2,
            y: center.y - iconSide / 2,
            width: iconSide,
            height: iconSide
        )

        var bestMatch: (item: DeckItem, slot: Int, center: CGPoint, overlap: CGFloat)?
        for entry in layout where entry.item.id != item.id && !entry.overflow {
            let targetCenter = Self.slotIconCenter(
                slot: entry.slot,
                in: homeGridFrame,
                metrics: metrics,
                showNames: store.options.showNames
            )
            let targetRect = CGRect(
                x: targetCenter.x - iconSide / 2,
                y: targetCenter.y - iconSide / 2,
                width: iconSide,
                height: iconSide
            )
            let inter = dragRect.intersection(targetRect)
            let ratio: CGFloat = inter.isNull ? 0 : (inter.width * inter.height) / iconArea
            if ratio > (bestMatch?.overlap ?? 0) {
                bestMatch = (entry.item, entry.slot, targetCenter, ratio)
            }
        }

        let isDraggingApp: Bool
        if case .app = item { isDraggingApp = true } else { isDraggingApp = false }

        // 1. Heavy overlap (>= 52% area, or >= 36% hysteresis once active) => MERGE.
        if isDraggingApp, let match = bestMatch {
            let threshold: CGFloat = (mergeTargetID == match.item.id) ? 0.36 : 0.52
            if match.overlap >= threshold {
                scheduleMerge(targetID: match.item.id)
                return
            }
        }

        // 2. Otherwise (no heavy overlap, or dragging a folder) => REFLOW.
        clearMergeCandidate()

        let localX = center.x - homeGridFrame.minX
        let localY = center.y - homeGridFrame.minY
        let col = min(max(0, Int(floor(localX / max(1, metrics.tileWidth)))), metrics.columns - 1)
        let row = min(max(0, Int(floor(localY / max(1, metrics.rowHeight)))), metrics.rows - 1)
        let rawSlot = row * metrics.columns + col
        let currentSlot = (previewPage == page ? previewSlot : nil)

        let targetSlot: Int?
        if let match = bestMatch, match.overlap > 0.04 {
            // Approaching / partially overlapping a neighbor without >= 52% overlap.
            let sameRow = currentSlot.map { $0 / metrics.columns == match.slot / metrics.columns } ?? false
            if let current = currentSlot, sameRow {
                let skirtingVertically = abs(center.y - match.center.y) > iconSide * 0.42
                if match.slot > current {
                    targetSlot = (center.x > match.center.x || skirtingVertically) ? match.slot : current
                } else if match.slot < current {
                    targetSlot = (center.x < match.center.x || skirtingVertically) ? match.slot : current
                } else {
                    targetSlot = current
                }
            } else {
                // Entering from another row or another page: insert before or after the touched neighbor.
                let desired = center.x < match.center.x ? match.slot : match.slot + 1
                targetSlot = min(max(0, desired), maxSlot)
            }
        } else if rawSlot >= filtered.count {
            // Past the last icon on this page -> append at end.
            targetSlot = maxSlot
        } else {
            // In the blank gap between icons.
            let gapCol = min(max(0, Int(floor(localX / max(1, metrics.tileWidth) + 0.5))), metrics.columns)
            let gapSlot = min(max(0, row * metrics.columns + gapCol), maxSlot)
            if let current = currentSlot, current / metrics.columns == row {
                // Same row: only move if pointer crossed into a different column beyond the current slot.
                let currentCol = current % metrics.columns
                let currentTileMinX = CGFloat(currentCol) * metrics.tileWidth
                let currentTileMaxX = CGFloat(currentCol + 1) * metrics.tileWidth
                if localX > currentTileMaxX {
                    targetSlot = min(max(0, rawSlot), maxSlot)
                } else if localX < currentTileMinX {
                    targetSlot = min(max(0, rawSlot), maxSlot)
                } else {
                    targetSlot = current
                }
            } else {
                targetSlot = gapSlot
            }
        }

        if let targetSlot, previewPage != page || previewSlot != targetSlot {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                previewPage = page
                previewSlot = targetSlot
            }
        }
    }

    private func currentDisplayedSlot(
        of id: String,
        pageItems: [DeckItem],
        filtered: [DeckItem],
        page: Int,
        capacity: Int
    ) -> Int? {
        let layout = homeVisualLayout(for: pageItems[...], pageIndex: page, capacity: capacity)
        return layout.first(where: { $0.item.id == id && $0.item.id != sourceID })?.slot
    }

    private func scheduleMerge(targetID: String) {
        if mergeTargetID == targetID || candidateMergeID == targetID { return }
        mergeTask?.cancel()
        candidateMergeID = targetID
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(85))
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

    private func updateFolderDrag(center: CGPoint, item: DeckItem, store: DeckStore) {
        let paddedTray = folderTrayFrame.insetBy(dx: -24, dy: -24)
        let outside = folderTrayFrame.width > 0 && !paddedTray.contains(center)
        if isOutsideFolder != outside {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                isOutsideFolder = outside
            }
        }
        guard !outside, let metrics = folderMetrics, let folder = store.openFolder else { return }
        let members = store.items(in: folder)
        let filteredCount = max(0, members.count - 1)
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
            let page = store.currentPage
            let ranges = store.activeRanges
            let pageItems = ranges.indices.contains(page) ? Array(store.homeItems[ranges[page]]) : []
            let slot = currentDisplayedSlot(
                of: targetID,
                pageItems: pageItems,
                filtered: pageItems.filter { $0.id != item.id },
                page: page,
                capacity: metrics.capacity
            ) ?? pageItems.firstIndex(where: { $0.id == targetID }) ?? 0

            let folderCenter = Self.slotIconCenter(
                slot: slot, in: homeGridFrame, metrics: metrics, showNames: store.options.showNames
            )
            let folderRect = CGRect(
                x: folderCenter.x - metrics.iconSize / 2,
                y: folderCenter.y - metrics.iconSize / 2,
                width: metrics.iconSize,
                height: metrics.iconSize
            )

            let miniIndex: Int
            let resultingFolderID: String?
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

        // 2. Reorder or cross-page move (including edge release).
        let destinationPage: Int
        if edgeDirection != 0 && store.currentPage == originPage && store.canTurnDuringDrag(edgeDirection) {
            destinationPage = store.currentPage + edgeDirection
            if destinationPage == store.pageCount { store.enablePendingPage() }
            store.setPage(destinationPage)
        } else {
            destinationPage = store.currentPage
        }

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
        let finalSlot = store.commitFolderDrag(item.id, in: folder.id, toSlot: targetSlot)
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

        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
            settlePosition = target
            settleSize = size
            settleOpacity = opacity
        }
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(270))
            guard let self, !Task.isCancelled, self.phase == .settling else { return }
            self.reset()
        }
    }

    private func cancelHoverTasks() {
        mergeTask?.cancel()
        mergeTask = nil
        candidateMergeID = nil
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
