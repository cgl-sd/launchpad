import AppKit
import SwiftUI

@MainActor
final class DeckPointerController {
    private enum Action {
        case pending(DeckItem?, center: CGPoint?)
        case item(DeckItem, offset: CGSize)
        case page
        case ignored
    }

    private let store: DeckStore
    private var action: Action?
    private var origin = CGPoint.zero
    private var items: [DeckItem] = []
    private var edgeTask: Task<Void, Never>?
    private var edgeStep = 0
    private var firstMove: TimeInterval?
    private var lastMotion: TimeInterval?
    private var previousX: CGFloat?
    private var velocity: CGFloat = 0

    init(store: DeckStore) { self.store = store }
    var isTracking: Bool { action != nil }

    func press(at point: CGPoint) -> Bool {
        guard let layout = store.pointerLayout else { return false }
        let betweenHeaderAndFooter = point.y >= layout.viewport.minY && point.y < layout.viewport.maxY
        guard layout.viewport.contains(point) || (!store.isBrowsingFolder && betweenHeaderAndFooter) else { return false }
        _ = cancel()
        let initialItems = store.items
        let slot = layout.slot(at: point, strict: true)
        let pressedItem = slot.flatMap { item(at: $0, in: initialItems) }
        action = .pending(pressedItem, center: slot?.center)
        origin = point
        items = initialItems
        return true
    }

    func move(to point: CGPoint, time: TimeInterval) -> Bool {
        guard let action else { return false }
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        switch action {
        case .pending(let item, let center):
            guard hypot(dx, dy) > 6 else { return true }
            firstMove = time
            if let item, let center, store.canArrange, let layout = store.pointerLayout {
                let offset = CGSize(width: center.x - origin.x, height: center.y - origin.y)
                self.action = .item(item, offset: offset)
                withAnimation(motion(.spring(response: 0.23, dampingFraction: 0.65))) {
                    store.dragPreview = DeckDragPreview(item: item, point: center, iconSize: layout.metrics.iconSize)
                }
            } else if store.isPaged && abs(dx) >= abs(dy) * 0.8 {
                self.action = .page
            } else {
                self.action = .ignored
            }
            return move(to: point, time: time)
        case .item(let item, let offset):
            store.dragPreview?.point = CGPoint(x: point.x + offset.width, y: point.y + offset.height)
            let hint = target(for: item, at: point)?.hint
            if store.pointerDropTarget != hint { store.pointerDropTarget = hint }
            updateEdge(for: point)
        case .page:
            if let previousX, let lastMotion {
                velocity = 0.6 * velocity + 0.4 * ((point.x - previousX) / max(0.008, time - lastMotion))
            }
            previousX = point.x
            lastMotion = time
            let width = max(240, store.pointerLayout?.viewport.width ?? 900)
            let edge = (dx > 0 && store.currentPage == 0) || (dx < 0 && store.currentPage == store.pageCount - 1)
            let offset = dx / width
            store.swipeOffset = edge ? min(max(offset * 0.24, -0.10), 0.10) : min(max(offset, -0.92), 0.92)
        case .ignored:
            break
        }
        return true
    }

    func release(at point: CGPoint, time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard let action else { return false }
        defer { _ = cancel() }
        switch action {
        case .pending(let pressedItem, _):
            guard hypot(point.x - origin.x, point.y - origin.y) <= 6 else { return true }
            let released = store.pointerLayout?.slot(at: point, strict: true).flatMap { item(at: $0, in: items) }
            if let pressedItem, pressedItem.id == released?.id {
                store.activate(pressedItem)
            } else if store.isBrowsingFolder {
                store.openFolderID = nil
            } else if store.options.clickOutsideToClose {
                store.dismiss?()
            }
        case .item(let source, _):
            withAnimation(motion(.snappy(duration: 0.29, extraBounce: 0.13))) {
                if let target = target(for: source, at: point) {
                    store.drop(source.id, on: target.item, position: target.hint.position)
                } else if store.isBrowsingFolder && store.folderPanel?.contains(point) == false {
                    store.moveOutOfFolder(source.id)
                    store.openFolderID = nil
                } else if let page = store.pointerPage(at: point), !store.isBrowsingFolder {
                    store.moveToPage(source.id, page: page)
                }
            }
        case .page:
            let dx = point.x - origin.x
            let duration = max(0.016, time - (firstMove ?? time))
            let quick = abs(dx) >= 36 && (abs(velocity) > 290 || abs(dx) / duration > 500)
                && time - (lastMotion ?? time) < 0.13
            let advance = abs(store.swipeOffset) >= 0.14 || quick
            withAnimation(motion(.snappy(duration: 0.28))) {
                if advance { store.setPage(store.currentPage + (dx < 0 ? 1 : -1)) }
                store.swipeOffset = 0
            }
        case .ignored:
            break
        }
        return true
    }

    @discardableResult
    func cancel() -> Bool {
        guard action != nil else { return false }
        action = nil
        items = []
        firstMove = nil
        lastMotion = nil
        previousX = nil
        velocity = 0
        edgeStep = 0
        edgeTask?.cancel()
        edgeTask = nil
        withAnimation(motion(.snappy(duration: 0.22))) {
            store.dragPreview = nil
            store.pointerDropTarget = nil
            store.swipeOffset = 0
        }
        return true
    }

    private func item(at slot: DeckPointerLayout.Slot, in items: [DeckItem]) -> DeckItem? {
        if store.isPaged && slot.index >= store.capacity { return nil }
        let index = slot.index + (store.isPaged ? store.currentPage * store.capacity : 0)
        return items.indices.contains(index) ? items[index] : nil
    }

    private func target(for source: DeckItem, at point: CGPoint) -> (item: DeckItem, hint: DeckDropTarget)? {
        guard let layout = store.pointerLayout else { return nil }
        let canMerge = !store.isBrowsingFolder && !source.id.hasPrefix("folder:")
        guard let slot = layout.slot(at: point, strict: false, canMerge: canMerge),
              let item = item(at: slot, in: items), item.id != source.id else { return nil }
        return (item, DeckDropTarget(id: item.id, position: slot.dropPosition))
    }

    private func updateEdge(for point: CGPoint) {
        guard store.isPaged, let frame = store.pointerLayout?.viewport else { return }
        let page = store.currentPage
        let step: Int
        if point.y >= frame.minY && point.y < frame.maxY && point.x < frame.minX + 27 && page > 0 {
            step = -1
        } else if point.y >= frame.minY && point.y < frame.maxY && point.x > frame.maxX - 27 && page < store.pageCount - 1 {
            step = 1
        } else {
            step = 0
        }
        guard edgeStep != step else { return }
        edgeStep = step
        edgeTask?.cancel()
        edgeTask = nil
        guard step != 0 else { return }
        store.pointerDropTarget = nil
        edgeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, !Task.isCancelled, case .item = self.action else { return }
            self.store.setPage(self.store.currentPage + step)
        }
    }

    private func motion(_ animation: Animation) -> Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : animation
    }
}
