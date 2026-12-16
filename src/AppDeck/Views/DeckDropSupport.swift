import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum DeckDragPayload {
    static let type = UTType(exportedAs: "com.cgl.appdeck.layout-item", conformingTo: .data)

    static func provider(for id: String) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { completion in
            completion(Data(id.utf8), nil)
            return nil
        }
        return provider
    }

    @MainActor
    static func takeSource(from info: DropInfo, store: DeckStore) -> String? {
        // The only source is our own drag session. Consume it before the destination changes.
        defer { store.clearDragState() }
        guard info.hasItemsConforming(to: [type]) else { return nil }
        return store.draggingItemID
    }
}

struct DeckTileDropDelegate: DropDelegate {
    let item: DeckItem
    let tileWidth: CGFloat
    let iconFrame: CGRect
    let canMerge: Bool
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
        guard let source = DeckDragPayload.takeSource(from: info, store: store),
              store.canDrop(source, on: item, position: position) else { return false }
        return store.drop(source, on: item, position: position)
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
        store.cancelDropEdgePaging()
    }

    private func dropPosition(at point: CGPoint) -> DeckStore.DropPosition {
        let allowsMerge = canMerge && !store.draggingFolder && iconFrame.contains(point)
        return DeckStore.DropPosition.at(point.x, width: tileWidth, canMerge: allowsMerge)
    }
}

struct DeckEdgeDropDelegate: DropDelegate {
    let direction: Int
    let store: DeckStore

    func validateDrop(info: DropInfo) -> Bool {
        store.draggingItemID != nil && store.canArrange && store.isPaged
            && (0..<store.pageCount).contains(store.currentPage + direction)
    }

    func dropEntered(info: DropInfo) {
        store.keepDraggingActive()
        store.updateDropEdge(direction)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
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
        guard let source = DeckDragPayload.takeSource(from: info, store: store),
              (0..<store.pageCount).contains(page) else { return false }
        store.moveToPage(source, page: page)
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
        guard let source = DeckDragPayload.takeSource(from: info, store: store),
              store.openFolder?.appIDs.contains(source) == true else { return false }
        store.moveOutOfFolder(source)
        store.openFolderID = nil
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
