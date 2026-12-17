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
    private var beforeOrganization: (layout: Arrangement, sort: DeckSort, page: Int)?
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
            if options.browsing != oldValue.browsing || options.sort != oldValue.sort { clearSelection() }
            if options.autoFill != oldValue.autoFill {
                swipe.reset()
                clearSelection()
                page = min(page, homePages.groups.count - 1)
            }
            if options.corner != oldValue.corner { hotCornerChanged?() }
            if options.sort == .manual, oldValue.sort != .manual {
                placeNewApps(unplacedVisibleAppIDs(in: apps))
            }
        }
    }
    private(set) var isLoading = true
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            swipe.reset()
            clearSelection()
            searchPage = 0
        }
    }
    var page = 0
    var searchPage = 0
    var selectedIndex: Int?
    var selectedIDs = Set<String>()
    var selectionRect: CGRect?
    var openFolderID: String? {
        didSet {
            guard openFolderID != oldValue else { return }
            swipe.reset()
            clearSelection()
            folderPage = 0
        }
    }
    var folderPage = 0
    var isRenamingFolder = false
    let swipe = DeckSwipeState()
    let drag = DeckDragSession()
    var pressedItemID: String?
    var searchBarFrame: CGRect = .zero
    var paginationFrame: CGRect = .zero
    var folderTitleFrame: CGRect = .zero
    private(set) var draggingItemID: String?
    private(set) var dropTarget: DeckDropTarget?
    var homeColumns = 7
    var homeCapacity = 35
    var screenTopInset: CGFloat = 0
    private(set) var pendingPage = false
    private(set) var mergeTargetID: String?
    private(set) var dragOriginPage: Int?
    var folderColumns = 4
    var folderCapacity = 16
    var showCount = 0
    var isPresented = false
    var isClosing = false
    var launchingItemID: String?
    var launchError: String?
    var shortcutLabel: String?
    var dismiss: (() -> Void)?
    var dismissForLaunch: (() -> Void)?
    var showSettings: ((SettingsDestination?) -> Void)?
    var restart: (() -> Void)?
    var displayOptionsChanged: (() -> Void)?
    var hotCornerChanged: (() -> Void)?
    var desktopWallpaper: CGImage? {
        didSet { wallpaperBrightness = nil }
    }
    @ObservationIgnored private var wallpaperBrightness: WallpaperBrightness?
    @ObservationIgnored private var lastDarkMenu: Bool?
    var wallpaperFrame: CGRect?

    // Sample the same area for all menus, independent of the clicked tile.
    // The dead band prevents small changes in a dynamic wallpaper from flipping the theme.
    var menuAppearance: NSAppearance? {
        let frame = wallpaperFrame ?? CGRect(origin: .zero, size: drag.rootSize)
        let area = frame.insetBy(dx: frame.width / 6, dy: frame.height / 6)
        let brightness = backdropBrightness(at: area, includeFolderShade: false).mean
        let threshold = lastDarkMenu.map { $0 ? 0.48 : 0.40 } ?? 0.44
        let dark = brightness < threshold
        lastDarkMenu = dark
        return NSAppearance(named: dark ? .darkAqua : .aqua)
    }

    func backdropBrightness(at rect: CGRect, includeFolderShade: Bool = true) -> (mean: Double, spread: Double) {
        // The HUD and frosted gradient are dark even without a wallpaper.
        let base = 0.14
        guard options.useDesktopWallpaper, !options.frostedBackground,
              let image = desktopWallpaper else { return (base, 0) }
        // Build only when selected, at most once per wallpaper frame.
        if wallpaperBrightness == nil { wallpaperBrightness = WallpaperBrightness(image: image) }
        let frame = wallpaperFrame ?? CGRect(origin: .zero, size: drag.rootSize)
        guard let sample = wallpaperBrightness?.sample(rect, in: frame) else { return (base, 0) }
        let opacity = options.wallpaperOpacity
        let gain = (1 - options.wallpaperDimming) * (includeFolderShade && isBrowsingFolder ? 0.88 : 1)
        return ((base * (1 - opacity) + sample.mean * opacity) * gain, sample.spread * opacity * gain)
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    var isScanning: Bool { refreshTask != nil }
    @ObservationIgnored private var edgePagingTask: Task<Void, Never>?
    @ObservationIgnored private var edgePagingDirection = 0
    @ObservationIgnored private var mergeTask: Task<Void, Never>?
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
        if arrangement.numberDuplicateDefaultFolders() { persist() }
    }

    var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isSearching: Bool { !trimmedQuery.isEmpty }
    var isBrowsingFolder: Bool { !isSearching && openFolderID != nil }
    var openFolder: AppFolder? { arrangement.folders.first { $0.id == openFolderID } }
    var isPaged: Bool { isBrowsingFolder || options.browsing == .pages }
    var canArrange: Bool { !isSearching }
    var draggingFolder: Bool { draggingItemID?.hasPrefix("folder:") == true }
    var hiddenApps: [InstalledApp] { apps.filter { hiddenIDs.contains($0.id) } }
    private var visibleAppIDs: Set<String> { Set(apps.filter { !hiddenIDs.contains($0.id) }.map(\.id)) }
    var columns: Int { isBrowsingFolder ? folderColumns : homeColumns }
    var capacity: Int { isBrowsingFolder ? folderCapacity : homeCapacity }

    var items: [DeckItem] {
        if isSearching {
            let query = trimmedQuery
            return apps.filter { options.showHiddenInSearch || !hiddenIDs.contains($0.id) }
                .compactMap { app in
                    let alias = arrangement.appNames?[app.id]
                    let score = alias?.localizedStandardContains(query) == true ? 5 : app.score(for: query)
                    return score.map { (app, $0) }
                }
                .sorted { lhs, rhs in
                    if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                    let comparison = lhs.0.name.localizedStandardCompare(rhs.0.name)
                    return comparison == .orderedSame ? lhs.0.id < rhs.0.id : comparison == .orderedAscending
                }
                .map { .app($0.0) }
        }

        if let openFolder { return items(in: openFolder) }
        return homeItems
    }

    func items(in folder: AppFolder) -> [DeckItem] {
        let visibleByID = Dictionary(uniqueKeysWithValues: apps.filter { !hiddenIDs.contains($0.id) }.map { ($0.id, $0) })
        return folder.appIDs.compactMap { visibleByID[$0].map(DeckItem.app) }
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

    func pageRanges(for items: [DeckItem], capacity: Int, home: Bool) -> [Range<Int>] {
        var starts = Set<Int>()
        // Ignore saved breaks while filling gaps. Toggling alone never rewrites the layout.
        if home, !options.autoFill, options.sort == .manual, let anchors = arrangement.pageStarts, !anchors.isEmpty {
            // A hidden or uninstalled first icon must not erase its page boundary.
            let boundaries = Set(anchors)
            let visible = Set(items.map(\.id))
            var index = 0
            for id in arrangement.order {
                if boundaries.contains(id) { starts.insert(index) }
                if visible.contains(id) { index += 1 }
            }
        }
        return DeckPages.ranges(count: items.count, capacity: capacity, starts: starts)
    }

    var activeRanges: [Range<Int>] {
        let visible = items
        guard isPaged else { return [visible.indices] }
        return pageRanges(for: visible, capacity: capacity, home: !isSearching && !isBrowsingFolder)
    }

    var pageCount: Int { activeRanges.count + (pendingPage ? 1 : 0) }

    var currentPage: Int {
        let requested = isSearching ? searchPage : (openFolderID == nil ? page : folderPage)
        return min(max(requested, 0), pageCount - 1)
    }

    func startCatalog() {
        if let cached = AppCatalog.cachedApps(sources: options.extraSources) {
            apps = cached
            isLoading = false
            placeNewApps(unplacedVisibleAppIDs(in: cached))
            normalizeFoldersIfNeeded()
        }
        refresh()
    }

    func refresh(force: Bool = false) {
        guard force || refreshTask == nil else { return }
        refreshTask?.cancel()
        let sources = options.extraSources
        refreshTask = Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                AppCatalog.scanOutcome(extraFolders: sources)
            }.value
            guard !Task.isCancelled else { return }
            if outcome.isComplete {
                let result = outcome.apps
                let previousIDs = Set(self?.apps.map(\.id) ?? [])
                if self?.apps != result {
                    self?.apps = result
                    Task.detached(priority: .utility) { AppCatalog.save(result, sources: sources) }
                    if let self {
                        let unplaced = self.unplacedVisibleAppIDs(in: result)
                        // With no previous catalog, only genuinely unplaced apps are new;
                        // this preserves the alphabetical first-run order.
                        let candidates = previousIDs.isEmpty ? unplaced : unplaced.filter { !previousIDs.contains($0) }
                        self.placeNewApps(candidates)
                    }
                    self?.normalizeFoldersIfNeeded()
                }
            } else if self?.apps.isEmpty == true {
                // An incomplete first scan can show what it found, but must not
                // persist a partial catalogue or prune folders from the layout.
                self?.apps = outcome.apps
            }
            self?.isLoading = false
            self?.refreshTask = nil
        }
    }

    func prepareToShow() {
        query = ""
        openFolderID = nil
        isRenamingFolder = false
        folderTitleFrame = .zero
        paginationFrame = .zero
        clearSelection()
        launchError = nil
        launchingItemID = nil
        pressedItemID = nil
        isPresented = false
        isClosing = false
        swipe.reset()
        clearDragState()
        if !options.rememberPage { page = 0 }
        showCount += 1
        // New apps may be installed or dragged into /Applications between
        // presentations; always reconcile the catalog when the launcher opens.
        refresh()
    }

    func setPage(_ newValue: Int, velocity: CGFloat = 0) {
        let count = pageCount
        let value = min(max(newValue, 0), count - 1)
        let previous = currentPage
        swipe.settle(from: previous, to: value, velocity: velocity)
        guard previous != value else { return }
        if isSearching {
            searchPage = value
        } else if openFolderID != nil {
            folderPage = value
        } else {
            page = value
        }
        selectedIndex = nil
    }

    func cancelSwipe(velocity: CGFloat = 0) {
        setPage(currentPage, velocity: velocity)
    }

    func moveSelection(_ offset: Int) {
        selectedIDs.removeAll()
        let count = items.count
        guard count > 0 else { return }
        let ranges = activeRanges
        let range = ranges[min(currentPage, ranges.count - 1)]
        let selection = selectedIndex.map { min(max($0 + offset, 0), count - 1) }
            ?? (offset < 0 ? range.upperBound - 1 : range.lowerBound)
        if let destination = ranges.firstIndex(where: { $0.contains(selection) }) { setPage(destination) }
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
            launchingItemID = app.id
            if let dismissForLaunch {
                dismissForLaunch()
            } else {
                dismiss?()
            }
            let configuration = NSWorkspace.OpenConfiguration()
            // NSWorkspace can invoke this callback off the main actor.
            NSWorkspace.shared.openApplication(at: app.url, configuration: configuration) { @Sendable [weak self] _, error in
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
        if drag.isDragging {
            drag.cancel(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            finishPendingPageIfUnused()
        } else if !selectedIDs.isEmpty || selectionRect != nil {
            clearSelection()
        } else if !query.isEmpty {
            query = ""
        } else if openFolderID != nil {
            openFolderID = nil
        } else {
            dismiss?()
        }
    }

    func setHidden(_ hidden: Bool, appID: String) {
        if hidden {
            hideApps([appID])
            return
        }
        hiddenIDs.remove(appID)
        defaults.set(Array(hiddenIDs).sorted(), forKey: "AppDeck.hidden.v1")
        clearSelection()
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

    func exportLayout(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(LayoutBackup(version: 1, arrangement: arrangement, hiddenIDs: hiddenIDs))
            .write(to: url, options: .atomic)
    }

    /// Imports a layout backup against a settled catalogue. If a scan is in
    /// flight, wait for it (and any replacement scan) so apps installed just
    /// before the import are not temporarily treated as missing.
    func importLayout(from url: URL) async throws {
        let backup = try JSONDecoder().decode(LayoutBackup.self, from: Data(contentsOf: url))
        guard backup.version == 1, backup.arrangement.isValid else { throw CocoaError(.fileReadCorruptFile) }
        while let scan = refreshTask {
            await scan.value
        }
        let installedIDs = Set(apps.map(\.id))
        var imported = backup.arrangement
        if !installedIDs.isEmpty {
            let folderIDs = Set(imported.folders.map(\.id))
            imported.order.removeAll { !folderIDs.contains($0) && !installedIDs.contains($0) }
            imported.folders = imported.folders.map { folder in
                var updated = folder
                updated.appIDs.removeAll { !installedIDs.contains($0) }
                return updated
            }
            imported.pageStarts = imported.pageStarts?.filter { imported.order.contains($0) }
            imported.appNames = imported.appNames?.filter { installedIDs.contains($0.key) }
            if imported.appNames?.isEmpty == true { imported.appNames = nil }
        }
        arrangement = imported
        arrangement.numberDuplicateDefaultFolders()
        // If the catalogue has not loaded yet, keep the imported layout intact;
        // the following scan will reconcile missing/new apps.
        hiddenIDs = installedIDs.isEmpty ? backup.hiddenIDs : backup.hiddenIDs.intersection(installedIDs)
        defaults.set(Array(hiddenIDs).sorted(), forKey: "AppDeck.hidden.v1")
        openFolderID = nil
        page = 0
        options.sort = .manual
        persist()
        guard !installedIDs.isEmpty else { return }
        // Apps present now but absent from the imported layout are new: place
        // them at the end of page 1, or at the back once page 1 is full.
        placeNewApps(unplacedVisibleAppIDs(in: apps))
        normalizeFoldersIfNeeded()
    }

    func createFolder(containing appID: String, nextTo targetID: String? = nil, open: Bool = true) {
        _ = createFolderReturningID(containing: appID, nextTo: targetID, open: open)
    }

    @discardableResult
    func createFolderReturningID(containing appID: String, nextTo targetID: String? = nil, open: Bool = true) -> String? {
        guard let targetID, targetID != appID else { return nil }
        var pages = homePages
        let id = "folder:" + UUID().uuidString
        let members = [targetID, appID]
        pages.remove(appID)
        let anchor = targetID
        if pages.page(of: anchor) != nil {
            pages.replace(anchor, with: [id])
        } else {
            pages.move(id, to: min(page, pages.groups.count - 1))
        }
        detachFromFolders(appID)
        let name = arrangement.nextFolderName()
        arrangement.folders.append(AppFolder(id: id, name: name, appIDs: members))
        savePages(pages, following: id)
        query = ""
        if open { openFolderID = id }
        return id
    }

    func enablePendingPage() {
        guard !options.autoFill else { return }
        pendingPage = true
    }

    func finishPendingPageIfUnused() {
        if pendingPage {
            pendingPage = false
            page = currentPage
        }
    }

    func folderNameTaken(_ name: String, excluding id: String) -> Bool {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return arrangement.folders.contains { $0.id != id && $0.name.lowercased() == cleaned }
    }

    func renameFolder(_ id: String, to name: String) {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !folderNameTaken(cleaned, excluding: id),
              let index = arrangement.folders.firstIndex(where: { $0.id == id }) else { return }
        arrangement.folders[index].name = cleaned
        arrangement.folders[index].autoCategory = nil
        persist()
    }

    func dissolveFolder(_ id: String) {
        guard let folder = arrangement.folders.first(where: { $0.id == id }) else { return }
        var pages = homePages
        pages.replace(id, with: folder.appIDs)
        arrangement.folders.removeAll { $0.id == id }
        if openFolderID == id { openFolderID = nil }
        savePages(pages)
    }

    func moveToFolder(_ appID: String, folderID: String) {
        groupApps([appID], into: folderID)
    }

    func moveOutOfFolder(_ appID: String) {
        guard let folder = arrangement.folders.first(where: { $0.appIDs.contains(appID) }) else { return }
        extractApps([appID], from: folder.id)
    }

    @discardableResult
    func drop(_ source: String, on target: DeckItem, position: DropPosition) -> Bool {
        guard canDrop(source, on: target, position: position) else { return false }
        if let folder = openFolder {
            guard let index = arrangement.folders.firstIndex(where: { $0.id == folder.id }) else { return false }
            var members = folder.appIDs.filter { $0 != source }
            guard let slot = members.firstIndex(of: target.id) else { return false }
            members.insert(source, at: slot + (position == .after ? 1 : 0))
            arrangement.folders[index].appIDs = members
            persist()
        } else if position == .inside {
            switch target {
            case .app(let app): createFolder(containing: source, nextTo: app.id, open: false)
            case .folder(let folder, _): moveToFolder(source, folderID: folder.id)
            }
        } else {
            var pages = homePages
            guard let destination = pages.page(of: target.id) else { return false }
            pages.remove(source)
            let group = pages.groups[destination]
            guard let slot = group.firstIndex(of: target.id) else { return false }
            let insertion = slot + (position == .after ? 1 : 0)
            pages.move(source, to: destination, before: insertion < group.count ? group[insertion] : nil)
            savePages(pages, following: source)
        }
        return true
    }

    @discardableResult
    func moveToPage(_ source: String, page targetPage: Int, append: Bool = false) -> Bool {
        guard openFolderID == nil, !isSearching else { return false }
        var pages = homePages
        guard let origin = pages.page(of: source), (0...pages.groups.count).contains(targetPage),
              origin != targetPage || append else { return false }
        if options.autoFill {
            guard targetPage < pages.groups.count else { return false }
            moveItems([source], toPage: targetPage, slot: append ? nil : 0)
            return true
        }
        let anchor = !append && targetPage < pages.groups.count ? pages.groups[targetPage].first : nil
        pages.move(source, to: targetPage, before: anchor)
        savePages(pages, following: source)
        return true
    }

    func beginDragging(_ id: String) {
        keepDraggingActive()
        cancelDropEdgePaging()
        swipe.reset()
        dragOriginPage = currentPage
        draggingItemID = id
        updateDropTarget(nil)
        // A drag can be cancelled before it reaches its first destination.
        if NSEvent.pressedMouseButtons & 1 != 0 { finishDraggingAfterExit() }
    }

    func keepDraggingActive() {
        dragExitTask?.cancel()
        dragExitTask = nil
    }

    func updateDropTarget(_ target: DeckDropTarget?) {
        keepDraggingActive()
        guard dropTarget != target else { return }
        dropTarget = target
        mergeTask?.cancel()
        mergeTargetID = nil
        guard let target, target.position == .inside else { return }
        // Briefly crossing an icon should not flash a folder preview.
        mergeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(170))
            guard !Task.isCancelled, self?.dropTarget == target else { return }
            self?.mergeTargetID = target.id
        }
    }

    func clearDropTarget(_ id: String) {
        if dropTarget?.id == id { updateDropTarget(nil) }
    }

    func clearDragState() {
        dragExitTask?.cancel()
        dragExitTask = nil
        draggingItemID = nil
        dragOriginPage = nil
        updateDropTarget(nil)
        cancelDropEdgePaging()
        drag.reset()
        finishPendingPageIfUnused()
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
            self.clearDragState()
        }
    }

    func canDrop(_ sourceID: String, on target: DeckItem, position: DropPosition) -> Bool {
        guard sourceID != target.id, canArrange,
              items.contains(where: { $0.id == target.id }) else { return false }
        let sourceIsApp = apps.contains { $0.id == sourceID }
        let sourceIsFolder = arrangement.folders.contains { $0.id == sourceID }
        guard sourceIsApp || sourceIsFolder else { return false }
        if let folder = openFolder {
            return sourceIsApp && folder.appIDs.contains(sourceID) && folder.appIDs.contains(target.id) && position != .inside
        }
        guard !arrangement.folders.contains(where: { $0.appIDs.contains(sourceID) }) else { return false }
        if position == .inside { return sourceIsApp }
        return true
    }

    func canTurnDuringDrag(_ step: Int) -> Bool {
        let activeDrag = draggingItemID != nil || drag.isDragging
        let origin = drag.isDragging ? drag.originPage : dragOriginPage
        guard activeDrag, isPaged, canArrange, step != 0 else { return false }
        let destination = currentPage + step
        if (0..<pageCount).contains(destination) { return true }
        return !options.autoFill && !isBrowsingFolder && !pendingPage && destination == pageCount
            && (activeRanges.last?.count != 1 || origin != currentPage)
    }

    func updateDropEdge(_ direction: Int?) {
        let step: Int
        switch direction {
        case -1: step = -1
        case 1: step = 1
        default: step = 0
        }
        guard canTurnDuringDrag(step) else {
            cancelDropEdgePaging()
            return
        }
        if edgePagingDirection == step && edgePagingTask != nil { return }
        edgePagingTask?.cancel()
        edgePagingDirection = step
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(450))
        edgePagingTask = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard let self, !Task.isCancelled, self.draggingItemID != nil else { return }
            let destination = self.currentPage + step
            self.edgePagingTask = nil
            self.edgePagingDirection = 0
            guard self.canTurnDuringDrag(step) else { return }
            if destination == self.pageCount { self.pendingPage = true }
            self.setPage(destination)
        }
    }

    func cancelDropEdgePaging() {
        edgePagingTask?.cancel()
        edgePagingTask = nil
        edgePagingDirection = 0
    }

    private var homePages: DeckPages {
        let visible = homeItems
        let ranges = pageRanges(for: visible, capacity: homeCapacity, home: true)
        return DeckPages(items: visible, ranges: ranges, capacity: homeCapacity)
    }

    private func savePages(_ layout: DeckPages, following id: String? = nil, preserveSort: Bool = false) {
        var layout = layout
        let incomplete = arrangement.folders.filter { folder in
            folder.appIDs.lazy.filter(visibleAppIDs.contains).count < 2
        }
        if !incomplete.isEmpty {
            let incompleteIDs = Set(incomplete.map(\.id))
            for folder in incomplete { layout.replace(folder.id, with: folder.appIDs) }
            arrangement.folders.removeAll { incompleteIDs.contains($0.id) }
            if let openFolderID, incompleteIDs.contains(openFolderID) { self.openFolderID = nil }
        }
        let visible = layout.groups.flatMap { $0 }
        let active = Set(visible + arrangement.folders.flatMap(\.appIDs))
        // Retain unavailable apps for a later rescan or unhide.
        let inactive = arrangement.order.filter { !active.contains($0) && !$0.hasPrefix("folder:") }
        arrangement.order = visible + inactive
        if !preserveSort, options.sort != .manual { options.sort = .manual }
        // Merges and removals can move the destination to a different page.
        let pages = options.autoFill ? homePages.groups : layout.groups.filter { !$0.isEmpty }
        arrangement.pageStarts = pages.dropFirst().compactMap(\.first)
        if let id, let destination = pages.firstIndex(where: { $0.contains(id) }) {
            page = destination
        } else {
            page = min(page, max(0, pages.count - 1))
        }
        persist()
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

    private func detachFromFolders(_ id: String) {
        for index in arrangement.folders.indices {
            arrangement.folders[index].appIDs.removeAll { $0 == id }
        }
    }

    /// A folder needs at least two visible members; otherwise its last icon
    /// takes the folder's grid slot and any hidden or unavailable members stay
    /// in the order so they can reappear later.
    private func normalizeFoldersIfNeeded() {
        guard arrangement.folders.contains(where: { folder in
            folder.appIDs.lazy.filter(visibleAppIDs.contains).count < 2
        }) else { return }
        savePages(homePages, preserveSort: true)
    }

    private func unplacedVisibleAppIDs(in list: [InstalledApp]) -> [String] {
        let placed = Set(arrangement.order).union(arrangement.folders.flatMap(\.appIDs))
        return list.filter { !hiddenIDs.contains($0.id) && !placed.contains($0.id) }.map(\.id)
    }

    /// Put newly discovered apps after the first page's existing icons. Once no
    /// first-page slot is left they continue at the end of the layout.
    private func placeNewApps(_ ids: [String]) {
        guard options.sort == .manual, !ids.isEmpty else { return }
        let incoming = Set(ids)
        let oldItems = homeItems.filter { !incoming.contains($0.id) }
        guard !oldItems.isEmpty else { return }

        // A reset layout keeps its implicit alphabetical order outside
        // arrangement.order; materialize it before inserting at a visible slot.
        let oldItemIDs = Set(oldItems.map(\.id))
        if oldItems.contains(where: { !arrangement.order.contains($0.id) }) {
            let inactive = arrangement.order.filter { !oldItemIDs.contains($0) }
            arrangement.order = oldItems.map(\.id) + inactive
        }

        let firstPageCount = pageRanges(for: oldItems, capacity: homeCapacity, home: true).first?.count ?? 0
        let free = max(0, homeCapacity - firstPageCount)
        let placedCount = min(free, ids.count)
        if placedCount > 0 {
            let placement = Array(ids.prefix(placedCount))
            if firstPageCount < oldItems.count,
               let boundary = arrangement.order.firstIndex(of: oldItems[firstPageCount].id) {
                arrangement.order.insert(contentsOf: placement, at: boundary)
            } else {
                arrangement.order.append(contentsOf: placement)
            }
        }
        if placedCount < ids.count {
            arrangement.order.append(contentsOf: ids.dropFirst(placedCount))
        }
        savePages(homePages)
    }

    private func persist() {
        beforeOrganization = nil
        clearSelection()
        if let data = try? JSONEncoder().encode(arrangement) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

extension Notification.Name {
    static let reopenForLaunchError = Notification.Name("AppDeck.reopenForLaunchError")
}

extension DeckStore {
    func clearSelection() {
        selectedIDs.removeAll()
        selectedIndex = nil
        selectionRect = nil
    }

    func isSelected(_ id: String, at index: Int) -> Bool {
        guard !drag.isActive else { return false }
        if !selectedIDs.isEmpty { return selectedIDs.contains(id) }
        return selectedIndex == index || (isSearching && selectedIndex == nil && index == 0)
    }

    func toggleSelection(_ id: String) {
        selectedIndex = nil
        if !selectedIDs.insert(id).inserted { selectedIDs.remove(id) }
    }

    func selection(including item: DeckItem) -> [DeckItem] {
        guard selectedIDs.contains(item.id) else { return [item] }
        return items.filter { selectedIDs.contains($0.id) }
    }

    func displayName(for item: DeckItem) -> String {
        if case .app = item, let alias = arrangement.appNames?[item.id] { return alias }
        return item.name
    }

    @discardableResult
    func moveItems(_ ids: [String], toPage target: Int, slot: Int?) -> Int {
        guard !isSearching, openFolderID == nil, let first = ids.first else { return 0 }
        var pages = homePages
        let moving = Set(ids)
        guard moving.count == ids.count, moving.isSubset(of: Set(pages.groups.joined())),
              (0...pages.groups.count).contains(target) else { return 0 }
        if !isPaged, let slot {
            pages.reorderContinuous(ids, slot: slot)
            savePages(pages)
            return homeItems.firstIndex { $0.id == first } ?? 0
        }
        if options.autoFill {
            guard pages.groups.indices.contains(target) else { return 0 }
            // In a continuous grid, removing an earlier icon also shifts the
            // destination page. Insert at the requested absolute grid slot.
            let limit = max(0, pages.groups[target].count - ids.count)
            let offset = target * homeCapacity + min(max(0, slot ?? limit), limit)
            pages.reorderContinuous(ids, slot: offset)
            savePages(pages, following: first)
            return pages.groups[page].firstIndex(of: first) ?? 0
        }
        pages.move(ids, to: target, slot: slot)
        let result = pages.groups[target].firstIndex(of: first) ?? 0
        savePages(pages, following: first)
        return result
    }

    /// Preserve hidden and unavailable members at their original positions.
    func reorderMembers(_ ids: [String], in folderID: String, toSlot slot: Int) -> Int? {
        guard isBrowsingFolder, openFolderID == folderID, !ids.isEmpty,
              let index = arrangement.folders.firstIndex(where: { $0.id == folderID }) else { return nil }
        var visible = items.map(\.id)
        let moving = Set(ids)
        guard moving.count == ids.count, moving.isSubset(of: Set(visible)) else { return nil }
        let range = activeRanges[currentPage]
        visible.removeAll { moving.contains($0) }
        let insertion = min(visible.count, range.lowerBound + min(max(0, slot), max(0, folderCapacity - ids.count)))
        visible.insert(contentsOf: ids, at: insertion)
        let shown = Set(visible)
        var members = arrangement.folders[index].appIDs
        let positions = members.indices.filter { shown.contains(members[$0]) }
        for (position, id) in zip(positions, visible) { members[position] = id }
        arrangement.folders[index].appIDs = members
        persist()
        return max(0, insertion - range.lowerBound)
    }

    /// Group an ordered set of apps in one layout write. Folders cannot nest.
    @discardableResult
    func groupApps(_ ids: [String], into destination: String? = nil, on target: String? = nil) -> String? {
        guard let first = ids.first, Set(ids).count == ids.count,
              Set(ids).isSubset(of: Set(apps.map(\.id))) else { return nil }
        var pages = homePages
        let anchor = target ?? first
        let result: String
        if let destination {
            guard let index = arrangement.folders.firstIndex(where: { $0.id == destination }),
                  Set(ids).isDisjoint(with: arrangement.folders[index].appIDs) else { return nil }
            for id in ids { pages.remove(id); detachFromFolders(id) }
            arrangement.folders[index].appIDs.append(contentsOf: ids)
            result = destination
        } else {
            let members = target.map { [$0] + ids } ?? ids
            guard members.count >= 2,
                  pages.page(of: anchor) != nil,
                  target == nil || (!ids.contains(anchor) && apps.contains { $0.id == anchor }) else { return nil }
            result = "folder:" + UUID().uuidString
            for id in ids where id != anchor { pages.remove(id) }
            pages.replace(anchor, with: [result])
            for id in members { detachFromFolders(id) }
            let name = arrangement.nextFolderName()
            arrangement.folders.append(AppFolder(id: result, name: name, appIDs: members))
        }
        savePages(pages, following: result)
        return result
    }

    func extractApps(_ ids: [String], from folderID: String) {
        guard let folder = arrangement.folders.first(where: { $0.id == folderID }),
              !ids.isEmpty, Set(ids).count == ids.count, Set(ids).isSubset(of: folder.appIDs) else { return }
        var pages = homePages
        pages.replace(folder.id, with: [folder.id] + ids)
        for id in ids { detachFromFolders(id) }
        savePages(pages, following: ids.first)
    }

    func hideApps(_ ids: [String]) {
        if !options.autoFill && options.sort == .manual && arrangement.pageStarts == nil { savePages(homePages) }
        hiddenIDs.formUnion(ids)
        defaults.set(Array(hiddenIDs).sorted(), forKey: "AppDeck.hidden.v1")
        clearSelection()
        normalizeFoldersIfNeeded()
    }

    func openApps(_ apps: [InstalledApp]) {
        guard let last = apps.last else { return }
        for app in apps.dropLast() {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            NSWorkspace.shared.openApplication(at: app.url, configuration: config) { _, _ in }
        }
        activate(.app(last))
    }
}

extension DeckStore {
    struct CategoryGroup: Identifiable {
        let id: AppCategory
        let title: String
        let members: [InstalledApp]
    }

    // Start from the catalog so even apps nested in a manually named folder are classified.
    func organizationGroups() -> [CategoryGroup] {
        let visible = apps.filter { !hiddenIDs.contains($0.id) }
        let buckets = Dictionary(grouping: visible) { $0.category ?? .other }
        return AppCategory.allCases.compactMap { category in
            guard let members = buckets[category] else { return nil }
            return CategoryGroup(id: category, title: category.title, members: members)
        }
    }

    func organize() {
        let groups = organizationGroups()
        guard !groups.isEmpty else { return }
        let previous = (layout: arrangement, sort: options.sort, page: page)
        let previousUndo = beforeOrganization
        let removed = arrangement.folders
        let rebuilt = groups.map { group in
            let id = removed.first { $0.autoCategory == group.id }?.id ?? "folder:" + UUID().uuidString
            return AppFolder(id: id, name: group.title, appIDs: group.members.map(\.id), autoCategory: group.id)
        }

        var pages = homePages
        for folder in removed { pages.remove(folder.id) }
        let regrouped = Set(rebuilt.flatMap(\.appIDs))
        for id in regrouped { pages.remove(id) }
        for folder in rebuilt { pages.move(folder.id, to: pages.groups.count - 1) }

        // Hidden or unavailable members of dissolved folders stay off the grid
        // until unhidden or rediscovered by a later scan.
        arrangement.folders = rebuilt
        arrangement.order += removed.flatMap(\.appIDs).filter { !regrouped.contains($0) }
        query = ""
        openFolderID = nil
        swipe.reset()
        page = 0
        savePages(pages)
        // A repeated, unchanged run must not replace the original undo snapshot.
        beforeOrganization = arrangement == previous.layout && options.sort == previous.sort ? previousUndo : previous
    }

    var canUndoOrganization: Bool { beforeOrganization != nil }

    func undoOrganization() {
        guard let previous = beforeOrganization else { return }
        swipe.reset()
        openFolderID = nil
        arrangement = previous.layout
        options.sort = previous.sort
        page = previous.page
        persist()
        normalizeFoldersIfNeeded()
    }
}
