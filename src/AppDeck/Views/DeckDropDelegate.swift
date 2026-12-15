import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let launchpadItem = UTType(exportedAs: "com.cgl.appdeck.layout-item", conformingTo: .data)
}

struct DeckDropDelegate: DropDelegate {
    let target: DeckItem
    let width: CGFloat
    let store: DeckStore
    let reduceMotion: Bool
    @Binding var hovering: DeckStore.DropPosition?

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.launchpadItem])
            && store.canArrange && store.draggedItemID != nil && store.draggedItemID != target.id
    }

    func dropEntered(info: DropInfo) { updateHover(position(info)) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let next = position(info)
        updateHover(next)
        return DropProposal(operation: next == nil ? .forbidden : .move)
    }

    func dropExited(info: DropInfo) { updateHover(nil) }

    func performDrop(info: DropInfo) -> Bool {
        guard let id = store.draggedItemID, let placement = position(info) else { return false }
        return withAnimation(reduceMotion ? nil : .snappy(duration: 0.29, extraBounce: 0.13)) {
            hovering = nil
            store.draggedItemID = nil
            return store.drop(id, on: target, position: placement)
        }
    }

    private func position(_ info: DropInfo) -> DeckStore.DropPosition? {
        guard validateDrop(info: info), let id = store.draggedItemID else { return nil }
        let canMerge = !store.isBrowsingFolder && !id.hasPrefix("folder:")
        return .at(info.location.x, width: width, canMerge: canMerge)
    }

    private func updateHover(_ next: DeckStore.DropPosition?) {
        if hovering != next { hovering = next }
    }
}
