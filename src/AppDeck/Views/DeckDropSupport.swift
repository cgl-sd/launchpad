import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum DeckDragPayload {
    static let type = UTType.utf8PlainText

    static func provider(for id: String) -> NSItemProvider {
        NSItemProvider(item: Data(id.utf8) as NSData, typeIdentifier: type.identifier)
    }

    @MainActor
    static func loadSourceID(
        from info: DropInfo, completion: @escaping @MainActor (String?) -> Void
    ) {
        guard let provider = info.itemProviders(for: [type]).first else {
            completion(nil)
            return
        }
        provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
            let sourceID = data.flatMap { String(data: $0, encoding: .utf8) }
            Task { @MainActor in completion(sourceID) }
        }
    }
}

struct DeckTileDropDelegate: DropDelegate {
    let item: DeckItem
    let tileWidth: CGFloat
    let canMerge: Bool
    let column: Int
    let columns: Int
    let store: DeckStore

    func validateDrop(info: DropInfo) -> Bool {
        guard let source = store.draggingItemID else { return false }
        return store.canDrop(source, on: item, position: .before)
    }

    func dropEntered(info: DropInfo) {
        update(with: info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(with: info)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        store.clearDropTarget(item.id)
        store.finishDraggingAfterExit()
    }

    func performDrop(info: DropInfo) -> Bool {
        let position = dropPosition(at: info.location)
        guard !info.itemProviders(for: [DeckDragPayload.type]).isEmpty else {
            store.clearDragState()
            return false
        }
        store.clearDragState()
        let targetID = item.id
        DeckDragPayload.loadSourceID(from: info) { [store] source in
            guard let source, let target = store.items.first(where: { $0.id == targetID }),
                  store.canDrop(source, on: target, position: position) else { return }
            store.drop(source, on: target, position: position)
        }
        return true
    }

    private func update(with info: DropInfo) {
        store.keepDraggingActive()
        guard let source = store.draggingItemID else { return }
        let position = dropPosition(at: info.location)
        if store.canDrop(source, on: item, position: position) {
            store.updateDropTarget(DeckDropTarget(id: item.id, position: position))
        } else {
            store.clearDropTarget(item.id)
        }
        store.updateDropEdge(edgeDirection(at: info.location.x))
    }

    private func dropPosition(at point: CGPoint) -> DeckStore.DropPosition {
        let allowsMerge = canMerge && !store.draggingFolder
        return DeckStore.DropPosition.at(point.x, width: tileWidth, canMerge: allowsMerge)
    }

    private func edgeDirection(at x: CGFloat) -> Int? {
        let threshold: CGFloat = 26
        if column == 0, x <= threshold { return -1 }
        if column == columns - 1, x >= tileWidth - threshold { return 1 }
        return nil
    }
}

struct DeckGridEdgeDropDelegate: DropDelegate {
    let width: CGFloat
    let store: DeckStore

    func validateDrop(info: DropInfo) -> Bool {
        guard let _ = store.draggingItemID else { return false }
        return store.canArrange && store.isPaged && store.pageCount > 1
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        store.keepDraggingActive()
        let threshold: CGFloat = 28
        let direction: Int? = if info.location.x <= threshold {
            -1
        } else if info.location.x >= width - threshold {
            1
        } else {
            nil
        }
        store.updateDropEdge(direction)
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        store.finishDraggingAfterExit()
    }

    func performDrop(info: DropInfo) -> Bool {
        store.clearDragState()
        return true
    }
}

struct DeckPageDropDelegate: DropDelegate {
    let page: Int
    let store: DeckStore

    func validateDrop(info: DropInfo) -> Bool {
        store.draggingItemID != nil && store.canArrange && store.openFolderID == nil
            && (0..<store.pageCount).contains(page)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        store.keepDraggingActive()
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        store.finishDraggingAfterExit()
    }

    func performDrop(info: DropInfo) -> Bool {
        guard (0..<store.pageCount).contains(page),
              !info.itemProviders(for: [DeckDragPayload.type]).isEmpty else { return false }
        store.clearDragState()
        let destination = page
        DeckDragPayload.loadSourceID(from: info) { [store] source in
            guard let source else { return }
            store.moveToPage(source, page: destination)
        }
        return true
    }
}

struct DeckFolderBackdropDropDelegate: DropDelegate {
    let store: DeckStore

    func validateDrop(info: DropInfo) -> Bool {
        guard let source = store.draggingItemID, let folder = store.openFolder else { return false }
        return store.canArrange && folder.appIDs.contains(source)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        store.keepDraggingActive()
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        store.finishDraggingAfterExit()
    }

    func performDrop(info: DropInfo) -> Bool {
        guard !info.itemProviders(for: [DeckDragPayload.type]).isEmpty else { return false }
        store.clearDragState()
        DeckDragPayload.loadSourceID(from: info) { [store] source in
            guard let source, let folder = store.openFolder,
                  folder.appIDs.contains(source) else { return }
            store.moveOutOfFolder(source)
            store.openFolderID = nil
        }
        return true
    }
}

struct DeckFolderSurfaceDropDelegate: DropDelegate {
    let store: DeckStore

    func validateDrop(info: DropInfo) -> Bool {
        store.draggingItemID != nil && store.isBrowsingFolder
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        store.keepDraggingActive()
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        store.finishDraggingAfterExit()
    }

    func performDrop(info: DropInfo) -> Bool {
        store.clearDragState()
        return true
    }
}
