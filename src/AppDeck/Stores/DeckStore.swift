import AppKit
import Observation

@MainActor @Observable
final class DeckStore {
    enum DropPosition: Equatable {
        case before, inside, after

        static func at(_ x: CGFloat, width: CGFloat, canMerge: Bool) -> Self {
            if !canMerge { return x < width / 2 ? .before : .after }
            if x < width * 0.26 { return .before }
            if x > width * 0.74 { return .after }
            return .inside
        }
    }

    private static let storageKey = "AppDeck.arrangement.v1"

    private(set) var apps: [InstalledApp] = []
    private(set) var arrangement: Arrangement
    private(set) var hiddenIDs: Set<String>
    private(set) var usage: [String: AppUsage]
    var options: DeckOptions {
        didSet {
            if let data = try? JSONEncoder().encode(options) {
                defaults.set(data, forKey: "AppDeck.options.v1")
            }
            if options.display != oldValue.display || options.displayScreen != oldValue.displayScreen
                || options.hideDock != oldValue.hideDock || options.frostedBackground != oldValue.frostedBackground
                || options.usesWallpaper != oldValue.usesWallpaper {
                displayOptionsChanged?()
            }
            if options.corner != oldValue.corner { hotCornerChanged?() }
        }
    }
    private(set) var isLoading = true
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            selectedIndex = nil
            searchPage = 0
        }
    }
    var page = 0
    var searchPage = 0
    var selectedIndex: Int?
    var openFolderID: String? {
        didSet {
            guard openFolderID != oldValue else { return }
            selectedIndex = nil
            folderPage = 0
        }
    }
    var folderPage = 0
    var isRenamingFolder = false
    var swipeOffset: CGFloat = 0
    private(set) var pageTurnOffset: CGFloat = 0
    private(set) var draggingItemID: String?
    private(set) var dropTarget: DeckDropTarget?
    var homeColumns = 7
    var homeCapacity = 28
    var folderColumns = 4
    var folderCapacity = 16
    var showCount = 0
    var launchError: String?
    var shortcutLabel: String?
    var dismiss: (() -> Void)?
    var showSettings: ((SettingsSection?) -> Void)?
    var restart: (() -> Void)?
    var displayOptionsChanged: (() -> Void)?
    var hotCornerChanged: (() -> Void)?
    var desktopWallpaper: CGImage?
    var wallpaperFrame: CGRect?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var lastSuccessfulScan = Date.distantPast
    @ObservationIgnored private var edgePagingTask: Task<Void, Never>?
    @ObservationIgnored private var edgePagingDirection = 0
    @ObservationIgnored private var dragExitTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let decoder = JSONDecoder()
        let savedLayout = defaults.data(forKey: Self.storageKey)
            .flatMap { try? decoder.decode(Arrangement.self, from: $0) }
        arrangement = savedLayout.flatMap { $0.isValid ? $0 : nil } ?? Arrangement()
        options = defaults.data(forKey: "AppDeck.options.v1")
            .flatMap { try? decoder.decode(DeckOptions.self, from: $0) } ?? DeckOptions()
        hiddenIDs = Set(defaults.stringArray(forKey: "AppDeck.hidden.v1") ?? [])
        usage = defaults.data(forKey: "AppDeck.usage.v1")
            .flatMap { try? decoder.decode([String: AppUsage].self, from: $0) } ?? [:]
    }

    var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isSearching: Bool { !trimmedQuery.isEmpty }
    var isBrowsingFolder: Bool { !isSearching && openFolderID != nil }
    var openFolder: AppFolder? { arrangement.folders.first { $0.id == openFolderID } }
    var isPaged: Bool { isBrowsingFolder || options.browsing == .pages }
    var canArrange: Bool { !isSearching }
    var draggingFolder: Bool { draggingItemID?.hasPrefix("folder:") == true }
    var hiddenApps: [InstalledApp] { apps.filter { hiddenIDs.contains($0.id) } }
    var columns: Int { isBrowsingFolder ? folderColumns : homeColumns }
    var capacity: Int { isBrowsingFolder ? folderCapacity : homeCapacity }

    var items: [DeckItem] {
        if isSearching {
            let query = trimmedQuery
            return apps.filter { options.showHiddenInSearch || !hiddenIDs.contains($0.id) }
                .compactMap { app in app.score(for: query).map { (app, $0) } }
                .sorted { lhs, rhs in
                    if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                    let comparison = lhs.0.name.localizedStandardCompare(rhs.0.name)
                    return comparison == .orderedSame ? lhs.0.id < rhs.0.id : comparison == .orderedAscending
                }
                .map { .app($0.0) }
        }

        if let openFolder {
            let visibleByID = Dictionary(uniqueKeysWithValues: apps.filter { !hiddenIDs.contains($0.id) }.map { ($0.id, $0) })
            return openFolder.appIDs.compactMap { visibleByID[$0].map(DeckItem.app) }
        }
        return homeItems
    }

    var homeItems: [DeckItem] {
        let visible = apps.filter { !hiddenIDs.contains($0.id) }
        let appByID = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, $0) })
        let foldersByID = Dictionary(uniqueKeysWithValues: arrangement.folders.map { ($0.id, $0) })
        let grouped = Set(arrangement.folders.flatMap(\.appIDs))
        if options.sort != .manual {
            let folders = arrangement.folders.map { folder in
                DeckItem.folder(folder, folder.appIDs.compactMap { appByID[$0] })
            }
            return folders + visible.filter { !grouped.contains($0.id) }.sorted(by: sortedBefore).map(DeckItem.app)
        }
        let explicit = arrangement.order.compactMap { id -> DeckItem? in
            if let folder = foldersByID[id] {
                return .folder(folder, folder.appIDs.compactMap { appByID[$0] })
            }
            guard let app = appByID[id], !grouped.contains(id) else { return nil }
            return .app(app)
        }
        let placed = Set(arrangement.order)
        return explicit + visible.filter { !placed.contains($0.id) && !grouped.contains($0.id) }.map(DeckItem.app)
    }

    var pageCount: Int {
        guard isPaged else { return 1 }
        return pageCount(for: items.count, capacity: capacity)
    }

    var currentPage: Int {
        let requested = isSearching ? searchPage : (openFolderID == nil ? page : folderPage)
        return min(max(requested, 0), pageCount - 1)
    }

    func pageCount(for itemCount: Int, capacity: Int) -> Int {
        max(1, (itemCount + capacity - 1) / capacity)
    }

    func refresh(force: Bool = false) {
        guard force || (refreshTask == nil && Date().timeIntervalSince(lastSuccessfulScan) >= 8) else { return }
        refreshTask?.cancel()
        let sources = options.extraSources
        refreshTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { AppCatalog.scan(extraFolders: sources) }.value
            guard !Task.isCancelled else { return }
            self?.apps = result
            self?.isLoading = false
            self?.refreshTask = nil
            self?.lastSuccessfulScan = Date()
        }
    }

    func prepareToShow() {
        query = ""
        openFolderID = nil
        selectedIndex = nil
        launchError = nil
        swipeOffset = 0
        pageTurnOffset = 0
        clearDragState()
        if !options.rememberPage { page = 0 }
        showCount += 1
        refresh()
    }

    func setPage(_ newValue: Int) {
        let value = min(max(newValue, 0), pageCount - 1)
        guard value != currentPage else { return }
        pageTurnOffset = swipeOffset
        if isSearching {
            searchPage = value
        } else if openFolderID != nil {
            folderPage = value
        } else {
            page = value
        }
        selectedIndex = nil
    }

    func moveSelection(_ offset: Int) {
        let count = items.count
        guard count > 0 else { return }
        let first = isPaged ? currentPage * capacity : 0
        let last = isPaged ? min(first + capacity - 1, count - 1) : count - 1
        let selection = selectedIndex.map { min(max($0 + offset, 0), count - 1) }
            ?? (offset < 0 ? last : first)
        if isPaged { setPage(selection / capacity) }
        selectedIndex = selection
    }

    func activateSelection() {
        let items = items
        guard let index = selectedIndex ?? (isSearching ? 0 : nil),
              items.indices.contains(index) else { return }
        activate(items[index])
    }

    func activate(_ item: DeckItem) {
        switch item {
        case .folder(let folder, _):
            openFolderID = folder.id
        case .app(let app):
            dismiss?()
            let configuration = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.openApplication(at: app.url, configuration: configuration) { [weak self] _, error in
                Task { @MainActor in
                    guard error != nil else {
                        self?.recordLaunch(app.id)
                        return
                    }
                    NotificationCenter.default.post(name: .reopenForLaunchError, object: nil)
                    self?.launchError = String(localized: "Could not open \(app.name).")
                    self?.refresh(force: true)
                }
            }
        }
    }

    func escape() {
        if !query.isEmpty {
            query = ""
        } else if openFolderID != nil {
            openFolderID = nil
        } else {
            dismiss?()
        }
    }

    func setHidden(_ hidden: Bool, appID: String) {
        if hidden { hiddenIDs.insert(appID) } else { hiddenIDs.remove(appID) }
        defaults.set(Array(hiddenIDs).sorted(), forKey: "AppDeck.hidden.v1")
        selectedIndex = nil
    }

    func addSource(_ url: URL) {
        let source = url.standardizedFileURL
        guard !options.extraSources.contains(source) else { return }
        options.extraSources.append(source)
        refresh(force: true)
    }

    func removeSource(_ url: URL) {
        options.extraSources.removeAll { $0 == url }
        refresh(force: true)
    }

    func resetLayout() {
        arrangement = Arrangement()
        openFolderID = nil
        page = 0
        options.sort = .manual
        persist()
    }

    func tidyLayout() {
        let visible = homeItems.map(\.id)
        let visibleSet = Set(visible)
        arrangement.order = visible + arrangement.order.filter { !visibleSet.contains($0) }
        options.sort = .manual
        query = ""
        openFolderID = nil
        page = 0
        persist()
    }

    func exportLayout(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(LayoutBackup(version: 1, arrangement: arrangement, hiddenIDs: hiddenIDs))
            .write(to: url, options: .atomic)
    }

    func importLayout(from url: URL) throws {
        let backup = try JSONDecoder().decode(LayoutBackup.self, from: Data(contentsOf: url))
        guard backup.version == 1, backup.arrangement.isValid else { throw CocoaError(.fileReadCorruptFile) }
        arrangement = backup.arrangement
        hiddenIDs = backup.hiddenIDs
        defaults.set(Array(hiddenIDs).sorted(), forKey: "AppDeck.hidden.v1")
        openFolderID = nil
        page = 0
        options.sort = .manual
        persist()
    }

    func createFolder(containing appID: String, nextTo targetID: String? = nil, open: Bool = true) {
        materializeOrder()
        let id = "folder:" + UUID().uuidString
        let items = targetID.map { [$0, appID] } ?? [appID]
        let anchor = targetID ?? appID
        let index = arrangement.order.firstIndex(of: anchor) ?? arrangement.order.endIndex
        arrangement.order.insert(id, at: index)
        items.forEach { removeFromLayout($0) }
        arrangement.folders.append(AppFolder(id: id, name: String(localized: "New Folder"), appIDs: items))
        persist()
        query = ""
        if open {
            openFolderID = id
        }
    }

    func renameFolder(_ id: String, to name: String) {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let index = arrangement.folders.firstIndex(where: { $0.id == id }) else { return }
        arrangement.folders[index].name = cleaned
        persist()
    }

    func dissolveFolder(_ id: String) {
        guard let folder = arrangement.folders.first(where: { $0.id == id }),
              let index = arrangement.order.firstIndex(of: id) else { return }
        arrangement.folders.removeAll { $0.id == id }
        arrangement.order.replaceSubrange(index...index, with: folder.appIDs)
        if openFolderID == id { openFolderID = nil }
        persist()
    }

    func moveToFolder(_ appID: String, folderID: String) {
        guard let index = arrangement.folders.firstIndex(where: { $0.id == folderID }),
              !arrangement.folders[index].appIDs.contains(appID) else { return }
        removeFromLayout(appID)
        arrangement.folders[index].appIDs.append(appID)
        persist()
    }

    func moveOutOfFolder(_ appID: String) {
        guard let folder = arrangement.folders.first(where: { $0.appIDs.contains(appID) }) else { return }
        materializeOrder()
        removeFromLayout(appID)
        let index = arrangement.order.firstIndex(of: folder.id) ?? arrangement.order.endIndex
        arrangement.order.insert(appID, at: min(index + 1, arrangement.order.count))
        persist()
    }

    @discardableResult
    func drop(_ source: String, on target: DeckItem, position: DropPosition) -> Bool {
        guard source != target.id, canArrange else { return false }
        let sourceIsApp = apps.contains { $0.id == source }
        guard sourceIsApp || arrangement.folders.contains(where: { $0.id == source }) else { return false }
        // Removing the source shifts the target by one slot. At a page boundary,
        // keep the inserted item on the page where the user released it.
        var insertAfter = position == .after
        if isPaged, position != .inside {
            let visible = items
            if let start = visible.firstIndex(where: { $0.id == source }),
               let end = visible.firstIndex(where: { $0.id == target.id }) {
                if start < end && end.isMultiple(of: capacity) { insertAfter = true }
                if start > end && (end + 1).isMultiple(of: capacity) { insertAfter = false }
            }
        }
        if let folder = openFolder {
            guard sourceIsApp, folder.appIDs.contains(target.id) else { return false }
            guard let index = arrangement.folders.firstIndex(where: { $0.id == folder.id }) else { return false }
            removeFromLayout(source)
            guard let targetIndex = arrangement.folders[index].appIDs.firstIndex(of: target.id) else { return false }
            arrangement.folders[index].appIDs.insert(source, at: targetIndex + (insertAfter ? 1 : 0))
        } else {
            adoptVisibleOrder()
            if sourceIsApp && position == .inside {
                switch target {
                case .app(let app): createFolder(containing: source, nextTo: app.id, open: false)
                case .folder(let folder, _): moveToFolder(source, folderID: folder.id)
                }
                return true
            }
            materializeOrder()
            removeFromLayout(source)
            guard let index = arrangement.order.firstIndex(of: target.id) else { return false }
            arrangement.order.insert(source, at: index + (insertAfter ? 1 : 0))
        }
        persist()
        return true
    }

    func moveToPage(_ source: String, page targetPage: Int) {
        guard openFolderID == nil, !isSearching, (0..<pageCount).contains(targetPage),
              let index = items.firstIndex(where: { $0.id == source }), index / capacity != targetPage else { return }
        adoptVisibleOrder()
        materializeOrder()
        let remaining = items.filter { $0.id != source }
        let destination = targetPage * capacity
        removeFromLayout(source)
        let insertion = remaining.indices.contains(destination)
            ? (arrangement.order.firstIndex(of: remaining[destination].id) ?? arrangement.order.endIndex)
            : arrangement.order.endIndex
        arrangement.order.insert(source, at: insertion)
        persist()
        setPage(targetPage)
    }

    func beginDragging(_ id: String) {
        keepDraggingActive()
        cancelDropEdgePaging()
        swipeOffset = 0
        draggingItemID = id
        dropTarget = nil
    }

    func keepDraggingActive() {
        dragExitTask?.cancel()
        dragExitTask = nil
    }

    func updateDropTarget(_ target: DeckDropTarget?) {
        keepDraggingActive()
        guard dropTarget != target else { return }
        dropTarget = target
    }

    func clearDropTarget(_ id: String) {
        if dropTarget?.id == id { dropTarget = nil }
    }

    func clearDragState() {
        dragExitTask?.cancel()
        dragExitTask = nil
        draggingItemID = nil
        dropTarget = nil
        cancelDropEdgePaging()
    }

    func finishDraggingAfterExit() {
        cancelDropEdgePaging()
        guard dropTarget == nil else {
            keepDraggingActive()
            return
        }
        dragExitTask?.cancel()
        dragExitTask = Task { [weak self] in
            // During a page turn there can be a gap with no registered destination.
            repeat {
                try? await Task.sleep(for: .milliseconds(180))
            } while !Task.isCancelled && NSEvent.pressedMouseButtons & 1 != 0
            guard let self, !Task.isCancelled, self.draggingItemID != nil, self.dropTarget == nil else { return }
            self.dragExitTask = nil
            self.draggingItemID = nil
            self.dropTarget = nil
        }
    }

    func canDrop(_ sourceID: String, on target: DeckItem, position: DropPosition) -> Bool {
        guard sourceID != target.id, canArrange,
              items.contains(where: { $0.id == target.id }) else { return false }
        let sourceIsApp = apps.contains { $0.id == sourceID }
        let sourceIsFolder = arrangement.folders.contains { $0.id == sourceID }
        guard sourceIsApp || sourceIsFolder else { return false }
        if let folder = openFolder {
            return sourceIsApp && folder.appIDs.contains(target.id) && position != .inside
        }
        if position == .inside { return sourceIsApp }
        return true
    }

    func updateDropEdge(_ direction: Int?) {
        let step: Int
        switch direction {
        case -1: step = -1
        case 1: step = 1
        default: step = 0
        }
        guard draggingItemID != nil, isPaged, step != 0,
              (0..<pageCount).contains(currentPage + step) else {
            cancelDropEdgePaging()
            return
        }
        if edgePagingDirection == step && edgePagingTask != nil { return }
        edgePagingTask?.cancel()
        edgePagingDirection = step
        edgePagingTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, !Task.isCancelled, self.draggingItemID != nil else { return }
            let destination = self.currentPage + step
            self.edgePagingTask = nil
            self.edgePagingDirection = 0
            guard (0..<self.pageCount).contains(destination) else { return }
            self.setPage(destination)
        }
    }

    func cancelDropEdgePaging() {
        edgePagingTask?.cancel()
        edgePagingTask = nil
        edgePagingDirection = 0
    }

    private func adoptVisibleOrder() {
        guard options.sort != .manual else { return }
        let visible = homeItems.map(\.id)
        let ids = Set(visible)
        arrangement.order = visible + arrangement.order.filter { !ids.contains($0) }
        options.sort = .manual
    }

    private func materializeOrder() {
        let placed = Set(arrangement.order + arrangement.folders.flatMap(\.appIDs))
        arrangement.order += apps.map(\.id).filter { !placed.contains($0) }
    }

    private func recordLaunch(_ id: String) {
        var record = usage[id] ?? AppUsage()
        record.launches += 1
        record.lastOpened = Date()
        usage[id] = record
        if let data = try? JSONEncoder().encode(usage) {
            defaults.set(data, forKey: "AppDeck.usage.v1")
        }
    }

    private func sortedBefore(_ lhs: InstalledApp, _ rhs: InstalledApp) -> Bool {
        switch options.sort {
        case .added:
            if lhs.added != rhs.added { return options.reverseSort ? lhs.added < rhs.added : lhs.added > rhs.added }
        case .recent:
            let left = usage[lhs.id]?.lastOpened ?? .distantPast
            let right = usage[rhs.id]?.lastOpened ?? .distantPast
            if left != right { return options.reverseSort ? left < right : left > right }
        case .frequent:
            let left = usage[lhs.id]?.launches ?? 0
            let right = usage[rhs.id]?.launches ?? 0
            if left != right { return options.reverseSort ? left < right : left > right }
        case .manual, .name:
            break
        }
        let comparison = lhs.name.localizedStandardCompare(rhs.name)
        if comparison == .orderedSame { return lhs.id < rhs.id }
        return options.reverseSort && options.sort == .name ? comparison == .orderedDescending : comparison == .orderedAscending
    }

    private func removeFromLayout(_ id: String) {
        arrangement.order.removeAll { $0 == id }
        for index in arrangement.folders.indices {
            arrangement.folders[index].appIDs.removeAll { $0 == id }
        }
    }

    private func persist() {
        selectedIndex = nil
        if let data = try? JSONEncoder().encode(arrangement) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

extension Notification.Name {
    static let reopenForLaunchError = Notification.Name("AppDeck.reopenForLaunchError")
}
