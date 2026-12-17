import AppKit
import SwiftUI

struct DeckItemMenu: View {
    let item: DeckItem
    let store: DeckStore

    var body: some View {
        let selection = store.selection(including: item)
        let ids = selection.map(\.id)
        let apps = selection.compactMap(\.app)
        let allApps = apps.count == selection.count
        let hidden = !store.hiddenIDs.isDisjoint(with: ids)
        if selection.count > 1 {
            Text(String(localized: "Selected \(selection.count) items"))
            Divider()
            if allApps {
                Button(String(localized: "Open")) { store.openApps(apps) }
                Divider()
            }
        } else if let app = item.app {
            Button(String(localized: "Open")) { store.activate(item) }
            Button(String(localized: "Show in Finder")) {
                store.dismissForLaunch?()
                NSWorkspace.shared.activateFileViewerSelecting([app.url])
            }
            Button(String(localized: "Add to Dock")) { AppActions.addToDock(app) }
            Divider()
        } else {
            Button(String(localized: "Open folder")) { store.openFolderID = item.id }
            Divider()
            Button(String(localized: "Rename")) {
                store.renameOnOpen = item.id
                store.openFolderID = item.id
            }
            Divider()
        }

        if allApps && ids.count > 1 && !hidden && !store.isSearching && !store.isBrowsingFolder {
            Button(String(localized: "Create New Folder")) {
                if let id = store.groupApps(ids) { store.openFolderID = id }
            }
        }
        if let folder = store.arrangement.folders.first(where: { Set(ids).isSubset(of: $0.appIDs) }) {
            Button(String(localized: "Move out of folder")) { store.extractApps(ids, from: folder.id) }
        }
        if !hidden {
            moveMenu(ids: ids, allApps: allApps)
        }
        if allApps {
            if hidden {
                Button(String(localized: "Show in launcher")) {
                    for id in ids { store.setHidden(false, appID: id) }
                }
            } else {
                Button(String(localized: "Hide")) { store.hideApps(ids) }
            }
        }
        if selection.count == 1 {
            Divider()
            if let app = item.app {
                Button(String(localized: "Get Info")) { AppActions.showInfo(app) }
                Button(String(localized: "Rename")) { AppActions.rename(app, store: store) }
                if AppActions.canTrash(app) {
                    Divider()
                    Button(String(localized: "Uninstall…")) { AppActions.confirmTrash(app, store: store) }
                }
            } else {
                Button(String(localized: "Ungroup folder")) { store.dissolveFolder(item.id) }
            }
        }
    }

    @ViewBuilder
    private func moveMenu(ids: [String], allApps: Bool) -> some View {
        let home = store.homeItems
        let pages = store.pageRanges(for: home, capacity: store.homeCapacity, home: true)
        let canMovePages = !store.isBrowsingFolder && !store.isSearching && store.isPaged
        let moving = Set(ids)
        let available = store.arrangement.folders.filter { moving.isDisjoint(with: $0.appIDs) }
        if canMovePages || (allApps && !available.isEmpty) {
            Menu(String(localized: "Move to")) {
                ForEach(pages.indices, id: \.self) { page in
                    let range = pages[page]
                    let current = moving.isSubset(of: home[range].map(\.id))
                    if canMovePages {
                        if page > 0 { Divider() }
                        Button {
                            store.moveItems(ids, toPage: page, slot: nil)
                        } label: {
                            if current {
                                Label(String(localized: "Page \(page + 1)"), systemImage: "checkmark")
                            } else {
                                Text(String(localized: "Page \(page + 1)"))
                            }
                        }
                        .disabled(current)
                    }
                    if allApps {
                        ForEach(home[range]) { target in
                            if case .folder(let folder, _) = target, available.contains(folder) {
                                Button(folder.name) { store.groupApps(ids, into: folder.id) }
                            }
                        }
                    }
                }
                if canMovePages && !store.options.autoFill {
                    Divider()
                    Button(String(localized: "New Page")) { store.moveItems(ids, toPage: pages.count, slot: nil) }
                }
            }
        }
    }
}
