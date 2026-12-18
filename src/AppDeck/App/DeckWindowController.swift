import AppKit
import Carbon
import SwiftUI

@MainActor
final class DeckWindowController {
    private enum PointerInteraction {
        case idle
        case pressingTile(
            item: DeckItem,
            page: Int,
            slot: Int,
            inFolder: Bool,
            start: CGPoint,
            selecting: Bool,
            iconCenter: CGPoint,
            iconSize: CGFloat
        )
        case draggingTile
        case selecting(start: CGPoint, initial: Set<String>)
        case pressingBlank(start: CGPoint, inFolder: Bool)
        case swipingBlank(startX: CGFloat, lastX: CGFloat, lastTime: TimeInterval, velocity: CGFloat)
    }

    let store = DeckStore()
    private let window = DeckWindow(
        contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true
    )
    private var dockBackdrop: NSWindow?
    private var settingsWindow: NSWindow? {
        window.childWindows?.first { $0 is SettingsWindow }
    }
    private var hasLauncherView = false
    private var previousApp: NSRunningApplication?
    private var previousPresentation: NSApplication.PresentationOptions?
    private var monitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var wallpaperSources: [DispatchSourceFileSystemObject] = []
    private var pointerState: PointerInteraction = .idle
    private var wheelTravel: CGFloat = 0
    private var lastWheelTime: TimeInterval = 0
    private var swipeVelocity: CGFloat = 0
    private var scrollEndTask: Task<Void, Never>?
    private var trackpadPage: Int?
    private var trackpadCount = 0
    private var wallpaperURL: URL?
    private var wallpaperTask: Task<Void, Never>?

    init() {
        store.swipe.window = window
        window.handleScroll = { [weak self] event in self?.handleScroll(event) == true }
        window.title = "Launchpad"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.autorecalculatesKeyViewLoop = false
        // Stay above the system menu bar so the borderless launcher covers it locally
        // without asking AppKit to hide the menu bar (which also hides the Dock).
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        if #available(macOS 15, *) {
            window.collectionBehavior.insert(.canJoinAllApplications)
        }
        store.dismiss = { [weak self] in self?.dismiss(reactivatePrevious: true, animated: true) }
        store.dismissForLaunch = { [weak self] in self?.dismiss(reactivatePrevious: false, animated: true) }
        store.displayOptionsChanged = { [weak self] in
            guard let self, self.window.isVisible else { return }
            self.applyDisplayConfiguration()
        }
    }

    func show() {
        var previousAppBeforeInterruption: NSRunningApplication?
        if store.isClosing {
            // Finish the interrupted dismissal first so the next presentation
            // goes through prepareToShow() and cannot inherit stale selection,
            // query, folder, presentation count or a stuck launching icon.
            previousAppBeforeInterruption = previousApp
            finishDismissal(reactivatePrevious: false)
        }
        guard !window.isVisible else { return }
        let frontmost = NSWorkspace.shared.frontmostApplication
        previousApp = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier
            ? previousAppBeforeInterruption
            : frontmost
        store.prepareToShow()
        pointerState = .idle
        let presentation = store.showCount
        if !hasLauncherView {
            window.contentView = Self.contentView(for: store)
            hasLauncherView = true
        }
        installEventMonitors()
        NSApp.activate()
        previousPresentation = NSApp.presentationOptions
        window.alphaValue = 0
        applyDisplayConfiguration()
        window.layoutIfNeeded()
        window.makeKeyAndOrderFront(nil)
        // Clear AppKit's automatic initial-first-responder selection so no cursor
        // appears in the search box until the user clicks it or starts typing.
        window.makeFirstResponder(nil)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window.isVisible, !self.store.isClosing,
                  self.store.showCount == presentation else { return }
            if self.store.query.isEmpty {
                self.window.makeFirstResponder(nil)
                NotificationCenter.default.post(name: .blurDeckSearch, object: nil)
            }
            let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            withAnimation(reduced ? .easeOut(duration: 0.12) : .easeOut(duration: 0.20)) {
                self.store.isPresented = true
            }
            self.fadeWindows(to: 1, duration: reduced ? 0.09 : 0.16)
        }
    }

    func showSettings(_ settings: SettingsController, section: SettingsDestination?) {
        show()
        pointerState = .idle
        store.pressedItemID = nil
        settings.show(over: window, section: section)
    }

    private func fadeWindows(to alpha: CGFloat, duration: TimeInterval, completion: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = alpha
            dockBackdrop?.animator().alphaValue = alpha
        } completionHandler: {
            MainActor.assumeIsolated { completion() }
        }
    }

    static func contentView(for store: DeckStore) -> NSView {
        hostingView(DeckView(store: store))
    }

    private static func hostingView<Content: View>(_ content: Content) -> NSView {
        // Keep the live system blur outside the SwiftUI layer that draws the wallpaper.
        let backdrop = NSVisualEffectView()
        backdrop.blendingMode = .behindWindow
        backdrop.material = .hudWindow
        backdrop.state = .active
        backdrop.appearance = NSAppearance(named: .darkAqua)
        let hosting = NSHostingView(rootView: content)
        hosting.sizingOptions = []
        hosting.frame = backdrop.bounds
        hosting.autoresizingMask = [.width, .height]
        backdrop.addSubview(hosting)
        return backdrop
    }

    private func applyDisplayConfiguration() {
        window.level = .statusBar
        window.hasShadow = false
        window.isMovableByWindowBackground = false
        NSApp.presentationOptions = store.options.hideDock
            ? [.autoHideDock, .autoHideMenuBar] : []
        fitScreen()
    }

    func updateVisibleScreen() {
        if window.isVisible { fitScreen() }
    }

    private func fitScreen() {
        let pointed = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        guard let primary = NSScreen.screens.first else { return }
        let screen = store.options.displayScreen == .main ? primary : (pointed ?? primary)
        store.screenTopInset = screen.safeAreaInsets.top
        let fullFrame = Self.fullScreenFrame(
            screenFrame: screen.frame, visibleFrame: screen.visibleFrame, hideDock: store.options.hideDock
        )
        if window.frame != fullFrame { window.setFrame(fullFrame, display: window.isVisible) }
        // Match the desktop crop even when a visible Dock shortens or shifts the window.
        store.wallpaperFrame = CGRect(
            x: screen.frame.minX - fullFrame.minX, y: fullFrame.maxY - screen.frame.maxY,
            width: screen.frame.width, height: screen.frame.height
        )
        fitDockBackdrop(screen: screen.frame, launcher: fullFrame)
        updateWallpaper(for: screen)
    }

    // The menu bar sits above the Dock. Extend the same wallpaper crop below
    // the Dock in a separate, shadowless window so the real Dock stays interactive.
    private func fitDockBackdrop(screen: CGRect, launcher: CGRect) {
        guard let strip = Self.dockStrip(screen: screen, launcher: launcher) else {
            dockBackdrop?.orderOut(nil)
            dockBackdrop = nil
            return
        }
        let panel = dockBackdrop ?? NSWindow(
            contentRect: strip, styleMask: .borderless, backing: .buffered, defer: true
        )
        panel.title = "Launchpad Background"
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.hasShadow = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        panel.collectionBehavior = window.collectionBehavior
        if dockBackdrop == nil { panel.alphaValue = window.alphaValue }
        let crop = CGRect(x: screen.minX - strip.minX, y: strip.maxY - screen.maxY,
                          width: screen.width, height: screen.height)
        panel.contentView = Self.hostingView(DockBackdrop(store: store, crop: crop))
        panel.setFrame(strip, display: true)
        panel.orderFront(nil)
        dockBackdrop = panel
    }

    static func dockStrip(screen: CGRect, launcher: CGRect) -> CGRect? {
        if launcher.minY > screen.minY {
            return screen.divided(atDistance: launcher.minY - screen.minY, from: .minYEdge).slice
        }
        if launcher.minX > screen.minX {
            return screen.divided(atDistance: launcher.minX - screen.minX, from: .minXEdge).slice
        }
        if launcher.maxX < screen.maxX {
            return screen.divided(atDistance: screen.maxX - launcher.maxX, from: .maxXEdge).slice
        }
        return nil
    }

    static func fullScreenFrame(screenFrame: NSRect, visibleFrame: NSRect, hideDock: Bool) -> NSRect {
        guard !hideDock else { return screenFrame }
        return NSRect(
            x: visibleFrame.minX,
            y: visibleFrame.minY,
            width: visibleFrame.width,
            height: screenFrame.maxY - visibleFrame.minY
        )
    }

    private func updateWallpaper(for screen: NSScreen, force: Bool = false) {
        let url = store.options.useDesktopWallpaper && !store.options.frostedBackground
            ? NSWorkspace.shared.desktopImageURL(for: screen) : nil
        guard force || url != wallpaperURL || (url != nil && wallpaperTask == nil) else { return }
        if url != wallpaperURL { store.desktopWallpaper = nil }
        wallpaperURL = url
        stopWallpaperUpdates()
        guard let url else {
            store.desktopWallpaper = nil
            return
        }
        watchWallpaperFile(url)
        // The system replaces its preferences file atomically. Watch the
        // directory for changes without reading the private settings format.
        watchWallpaperFile(URL.applicationSupportDirectory.appending(path: "com.apple.wallpaper/Store"))
        wallpaperTask = Task { [weak self] in
            let playback = await Task.detached(priority: .userInitiated) { DesktopWallpaperPlayback(url: url) }.value
            while !Task.isCancelled {
                guard let self, self.window.isVisible else { return }
                let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let update = await playback.update(dark: dark)
                guard !Task.isCancelled else { return }
                if let image = update.image { self.store.desktopWallpaper = image }
                guard let delay = update.delay else { return }
                try? await Task.sleep(for: delay)
            }
        }
    }

    private func stopWallpaperUpdates() {
        wallpaperTask?.cancel()
        wallpaperTask = nil
        for source in wallpaperSources { source.cancel() }
        wallpaperSources.removeAll()
    }

    private func watchWallpaperFile(_ url: URL) {
        let fd = open(url.path, O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main
        )
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in self?.refreshVisibleWallpaper() }
        source.resume()
        wallpaperSources.append(source)
    }

    private func refreshVisibleWallpaper() {
        guard window.isVisible, !store.isClosing, let screen = window.screen else { return }
        updateWallpaper(for: screen, force: true)
    }

    func toggle() {
        if window.isVisible && !store.isClosing {
            dismiss()
        } else {
            show()
        }
    }

    func dismiss(reactivatePrevious: Bool = true, animated: Bool = true) {
        guard window.isVisible else { return }
        if let settingsWindow {
            // A file panel or confirmation sheet must not keep a statusBar-level
            // settings window alive after the launcher itself has been dismissed.
            if let sheet = settingsWindow.attachedSheet {
                settingsWindow.endSheet(sheet, returnCode: .cancel)
            }
            settingsWindow.close()
        }
        pointerState = .idle
        store.pressedItemID = nil
        if animated {
            guard !store.isClosing else { return }
            let presentation = store.showCount
            let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let duration: TimeInterval = reduced ? 0.10 : 0.20
            store.isClosing = true
            window.ignoresMouseEvents = true
            withAnimation(.easeOut(duration: duration)) {
                store.isPresented = false
            }
            fadeWindows(to: 0, duration: duration) { [weak self] in
                guard let self, self.store.isClosing, self.store.showCount == presentation else { return }
                self.finishDismissal(reactivatePrevious: reactivatePrevious)
            }
        } else {
            finishDismissal(reactivatePrevious: reactivatePrevious)
        }
    }

    private func finishDismissal(reactivatePrevious: Bool) {
        pointerState = .idle
        store.pressedItemID = nil
        store.drag.reset()
        store.finishPendingPageIfUnused()
        store.swipe.reset()
        stopWallpaperUpdates()
        dockBackdrop?.orderOut(nil)
        dockBackdrop = nil
        window.orderOut(nil)
        // Reuse the neutral home grid on the next invocation. A transient
        // editor, search, or folder needs a fresh view and focus state.
        if store.openFolderID != nil || !store.query.isEmpty {
            window.contentView = nil
            hasLauncherView = false
        }
        store.isPresented = false
        store.isClosing = false
        window.ignoresMouseEvents = false
        removeEventMonitors()
        if let previousPresentation {
            NSApp.presentationOptions = previousPresentation
            self.previousPresentation = nil
        }
        if reactivatePrevious && NSApp.isActive { previousApp?.activate() }
        previousApp = nil
    }

    private func removeEventMonitors() {
        scrollEndTask?.cancel()
        scrollEndTask = nil
        trackpadPage = nil
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        for (center, observer) in observers { center.removeObserver(observer) }
        observers.removeAll()
    }

    private func installEventMonitors() {
        removeEventMonitors()
        wheelTravel = 0
        lastWheelTime = 0
        swipeVelocity = 0
        pointerState = .idle

        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        let changes: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.activeSpaceDidChangeNotification),
            (workspace, NSWorkspace.didWakeNotification),
            (.default, .NSSystemClockDidChange),
            (.default, .NSSystemTimeZoneDidChange),
            (distributed, Notification.Name("AppleInterfaceThemeChangedNotification")),
            (distributed, Notification.Name("com.apple.desktop"))
        ]
        for (center, name) in changes {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshVisibleWallpaper() }
            }
            observers.append((center, observer))
        }

        let events: [(NSEvent.EventTypeMask, (NSEvent) -> NSEvent?)] = [
            (.keyDown, { [weak self] in self?.handleKey($0) }),
            ([.leftMouseDown, .rightMouseDown], { [weak self] in self?.handleMouseDown($0) }),
            (.leftMouseDragged, { [weak self] in self?.handleLeftMouseDragged($0) }),
            (.leftMouseUp, { [weak self] in self?.handleLeftMouseUp($0) }),
            (.mouseMoved, { [weak self] event in
                self?.recoverReleasedDragIfNeeded()
                return event
            })
        ]
        for (mask, handler) in events {
            if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: handler) {
                monitors.append(monitor)
            }
        }
    }

    // MARK: - Window-level Pointer Handling (Click, Drag, Merge, Cross-Page, Blank Swipe)

    private func deckPoint(for event: NSEvent) -> CGPoint {
        let loc: NSPoint
        if event.window === window {
            loc = event.locationInWindow
        } else {
            let screenPoint = NSEvent.mouseLocation
            loc = window.convertPoint(fromScreen: screenPoint)
        }
        let height = window.contentView?.bounds.height ?? window.frame.height
        return CGPoint(x: loc.x, y: height - loc.y)
    }

    private func handleMouseDown(_ event: NSEvent) -> NSEvent? {
        guard window.isVisible, !store.isClosing, event.window === window else { return event }
        if let settingsWindow {
            if settingsWindow.attachedSheet == nil { settingsWindow.close() }
            return nil
        }
        let pt = deckPoint(for: event)

        if event.type == .rightMouseDown || event.modifierFlags.contains(.control) {
            guard !store.drag.isActive, !store.isRenamingFolder,
                  !store.searchBarFrame.contains(pt), !store.folderTitleFrame.contains(pt) else { return event }
            let hit = store.isBrowsingFolder ? hitTestFolderTile(at: pt) : hitTestHomeTile(at: pt)
            guard let hit, let view = window.contentView else {
                if !store.isBrowsingFolder { DeckMoreMenuController.shared.show(store: store); return nil }
                return event
            }
            if !store.selectedIDs.contains(hit.item.id) { store.clearSelection() }
            guard #available(macOS 14.4, *) else { return event }
            let menu = NSHostingMenu(rootView: DeckItemMenu(item: hit.item, store: store))
            menu.appearance = store.menuAppearance
            NSMenu.popUpContextMenu(menu, with: event, for: view)
            return nil
        }

        // Inline update actions occupy the gap immediately below the search bar.
        let search = store.searchBarFrame
        if !store.isBrowsingFolder, UpdateChecker.shared.showsLauncherStatus,
           CGRect(x: search.minX, y: search.maxY, width: search.width, height: 29).contains(pt) {
            return event
        }

        // Let the search bar & more button handle clicks natively.
        if !store.isBrowsingFolder && store.searchBarFrame.insetBy(dx: -4, dy: -4).contains(pt) {
            let moreArea = pt.x >= store.searchBarFrame.maxX - 42
            if !moreArea {
                NotificationCenter.default.post(name: .focusDeckSearch, object: nil)
            }
            return event
        }

        // Clicking outside the search bar clears focus so no stray cursor remains.
        if window.firstResponder is NSTextView && !store.isRenamingFolder {
            window.makeFirstResponder(nil)
            NotificationCenter.default.post(name: .blurDeckSearch, object: nil)
        }

        // Let pagination dots and folder rename field handle clicks natively.
        if store.paginationFrame.width > 0 && store.paginationFrame.insetBy(dx: -6, dy: -6).contains(pt) {
            return event
        }
        if store.isBrowsingFolder && store.folderTitleFrame.width > 0 && store.folderTitleFrame.contains(pt) {
            return event
        }
        if store.isRenamingFolder {
            return event
        }
        // The visible track is translated while a swipe settles, but hit testing
        // uses the destination page's static slots. Ignore tile/blank clicks
        // until the track stops so a click cannot open the wrong app or dismiss.
        if store.swipe.isSwiping || store.swipe.departure != nil {
            return nil
        }

        let inFolder = store.isBrowsingFolder
        let selecting = event.modifierFlags.contains(.command)
        let hit = inFolder ? hitTestFolderTile(at: pt) : hitTestHomeTile(at: pt)
        if let hit {
            if !selecting && !store.selectedIDs.contains(hit.item.id) { store.clearSelection() }
            store.pressedItemID = hit.item.id
            pointerState = .pressingTile(
                item: hit.item, page: store.currentPage, slot: hit.slot,
                inFolder: inFolder, start: pt, selecting: selecting,
                iconCenter: hit.iconCenter, iconSize: hit.iconSize
            )
            return nil
        }
        if selecting {
            pointerState = .selecting(start: pt, initial: store.selectedIDs)
        } else if !store.isPaged && store.selectedIDs.isEmpty {
            return event
        } else {
            pointerState = .pressingBlank(start: pt, inFolder: inFolder)
        }
        return nil
    }

    private func updateSelection(from start: CGPoint, to point: CGPoint, initial: Set<String>) {
        let folder = store.isBrowsingFolder
        guard let metrics = folder ? store.drag.folderMetrics : store.drag.homeMetrics else { return }
        let grid = folder ? store.drag.folderGridFrame : store.drag.contentFrame
        let viewport = folder ? grid : store.drag.homeGridFrame
        let rect = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                          width: abs(start.x - point.x), height: abs(start.y - point.y))
        store.selectionRect = rect
        store.selectedIndex = nil
        let ranges = store.activeRanges
        guard ranges.indices.contains(store.currentPage) else { return }
        let range = ranges[store.currentPage]
        let half = metrics.iconSize / 2
        var ids = initial
        for (slot, item) in store.items[range].enumerated() {
            let center = DeckDragSession.slotIconCenter(
                slot: slot, in: grid, metrics: metrics, showNames: store.options.showNames
            )
            let icon = CGRect(x: center.x - half, y: center.y - half, width: half * 2, height: half * 2)
            if rect.intersection(viewport).intersects(icon) { ids.insert(item.id) }
        }
        if ids != store.selectedIDs { store.selectedIDs = ids }
    }

    private func handleLeftMouseDragged(_ event: NSEvent) -> NSEvent? {
        guard window.isVisible, !store.isClosing else { return event }
        let pt = deckPoint(for: event)

        switch pointerState {
        case .idle:
            return event

        case .pressingTile(let item, let page, let slot, let inFolder, let start, let selecting, let iconCenter, let iconSize):
            let distance = hypot(pt.x - start.x, pt.y - start.y)
            if distance >= 5 {
                store.pressedItemID = nil
                if store.canArrange && !store.isRenamingFolder {
                    if selecting && !store.selectedIDs.contains(item.id) { store.toggleSelection(item.id) }
                    pointerState = .draggingTile
                    store.drag.begin(
                        item: item,
                        inFolder: inFolder,
                        page: page,
                        slot: slot,
                        iconCenter: iconCenter,
                        pointer: start,
                        iconSize: iconSize,
                        selection: store.selection(including: item)
                    )
                    store.drag.updatePointer(pt, store: store)
                }
            }
            return nil

        case .selecting(let start, let initial):
            updateSelection(from: start, to: pt, initial: initial)
            return nil

        case .draggingTile:
            store.drag.updatePointer(pt, store: store)
            return nil

        case .pressingBlank(let start, _):
            let dx = pt.x - start.x
            let dy = pt.y - start.y
            if store.isPaged && store.pageCount > 1 && abs(dx) >= 8 && abs(dx) >= abs(dy) * 0.65 {
                pointerState = .swipingBlank(
                    startX: start.x,
                    lastX: pt.x,
                    lastTime: event.timestamp,
                    velocity: 0
                )
                store.swipe.begin()
                updateBlankSwipe(currentX: pt.x, startX: start.x)
            }
            return nil

        case .swipingBlank(let startX, let lastX, let lastTime, let prevVelocity):
            let dt = max(event.timestamp - lastTime, 0.004)
            let instant = (pt.x - lastX) / dt
            let smoothed = 0.55 * prevVelocity + 0.45 * instant
            pointerState = .swipingBlank(
                startX: startX,
                lastX: pt.x,
                lastTime: event.timestamp,
                velocity: smoothed
            )
            updateBlankSwipe(currentX: pt.x, startX: startX)
            return nil
        }
    }

    private func handleLeftMouseUp(_ event: NSEvent) -> NSEvent? {
        let pt = deckPoint(for: event)
        switch pointerState {
        case .idle:
            if store.drag.isDragging {
                store.drag.end(store: store, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            }
            return event

        case .selecting(let start, let initial):
            if hypot(pt.x - start.x, pt.y - start.y) >= 4 {
                updateSelection(from: start, to: pt, initial: initial)
            } else {
                store.clearSelection()
            }
            store.selectionRect = nil
            pointerState = .idle
            return nil
        case .pressingTile(let item, _, _, _, let start, let selecting, _, _):
            store.pressedItemID = nil
            pointerState = .idle
            if hypot(pt.x - start.x, pt.y - start.y) < 18 {
                if selecting {
                    store.toggleSelection(item.id)
                } else if !store.selectedIDs.isEmpty {
                    store.clearSelection()
                } else {
                    store.activate(item)
                }
            }
            return nil

        case .draggingTile:
            pointerState = .idle
            if pt != store.drag.pointer {
                store.drag.updatePointer(pt, store: store)
            }
            store.drag.end(store: store, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            return nil

        case .pressingBlank(let start, let inFolder):
            pointerState = .idle
            if hypot(pt.x - start.x, pt.y - start.y) < 14 {
                if !store.selectedIDs.isEmpty {
                    store.clearSelection()
                } else if inFolder {
                    store.openFolderID = nil
                } else if store.options.clickOutsideToClose {
                    store.dismiss?()
                }
            }
            return nil

        case .swipingBlank(let startX, _, _, let velocity):
            pointerState = .idle
            let dx = pt.x - startX
            let span = max(300, window.frame.width * 0.62)
            let page = store.currentPage
            let atEdge = (dx > 0 && page == 0) || (dx < 0 && page == store.pageCount - 1)
            let reachedDistance = abs(dx) >= max(40, window.frame.width * 0.11)
            let quickFlick = abs(dx) > 14 && abs(velocity) > 220 && dx * velocity > 0
            let pageVelocity = min(max(-velocity / span, -6.5), 6.5)
            if !atEdge && (reachedDistance || quickFlick) {
                store.setPage(page + (dx < 0 ? 1 : -1), velocity: pageVelocity)
            } else {
                store.cancelSwipe(velocity: pageVelocity)
            }
            return nil
        }
    }

    private func recoverReleasedDragIfNeeded() {
        guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
        if case .draggingTile = pointerState {
            pointerState = .idle
            store.drag.end(store: store, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        } else if store.drag.isDragging {
            store.drag.end(store: store, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
    }

    private func updateBlankSwipe(currentX: CGFloat, startX: CGFloat) {
        let span = max(300, window.frame.width * 0.62)
        let raw = (currentX - startX) / span
        store.swipe.track(raw, page: store.currentPage, count: store.pageCount)
    }

    private func hitTestHomeTile(at pt: CGPoint) -> (item: DeckItem, slot: Int, iconCenter: CGPoint, iconSize: CGFloat)? {
        guard let metrics = store.drag.homeMetrics, store.drag.homeGridFrame.width > 0 else { return nil }
        if !store.isPaged && !store.drag.homeGridFrame.contains(pt) { return nil }
        let items = store.items
        let ranges = store.activeRanges
        let page = store.currentPage
        guard ranges.indices.contains(page) else { return nil }
        let slice = items[ranges[page]]
        return hitTestSlice(slice, at: pt, gridFrame: store.drag.contentFrame, metrics: metrics, inFolder: false)
    }

    private func hitTestFolderTile(at pt: CGPoint) -> (item: DeckItem, slot: Int, iconCenter: CGPoint, iconSize: CGFloat)? {
        guard let folder = store.openFolder,
              let metrics = store.drag.folderMetrics,
              store.drag.folderGridFrame.width > 0 else { return nil }
        let members = store.items(in: folder)
        let ranges = store.pageRanges(for: members, capacity: metrics.capacity, home: false)
        let page = min(max(0, store.folderPage), max(0, ranges.count - 1))
        guard ranges.indices.contains(page) else { return nil }
        let slice = members[ranges[page]]
        return hitTestSlice(slice, at: pt, gridFrame: store.drag.folderGridFrame, metrics: metrics, inFolder: true)
    }

    private func hitTestSlice(
        _ slice: ArraySlice<DeckItem>,
        at pt: CGPoint,
        gridFrame: CGRect,
        metrics: DeckGridMetrics,
        inFolder: Bool
    ) -> (item: DeckItem, slot: Int, iconCenter: CGPoint, iconSize: CGFloat)? {
        let labelOffset = inFolder ? 6 : 1 + metrics.selectionPadding(showNames: true)
        for (slot, item) in slice.enumerated() {
            let center = DeckDragSession.slotIconCenter(
                slot: slot,
                in: gridFrame,
                metrics: metrics,
                showNames: store.options.showNames
            )
            let half = metrics.iconSize / 2
            let iconHit = CGRect(
                x: center.x - half - 8,
                y: center.y - half - 6,
                width: metrics.iconSize + 16,
                height: metrics.iconSize + 12
            )
            if iconHit.contains(pt) {
                return (item, slot, center, metrics.iconSize)
            }
            if store.options.showNames {
                let labelHit = CGRect(
                    x: center.x - metrics.tileWidth * 0.44,
                    y: center.y + half + labelOffset,
                    width: metrics.tileWidth * 0.88,
                    height: 22
                )
                if labelHit.contains(pt) {
                    return (item, slot, center, metrics.iconSize)
                }
            }
        }
        return nil
    }

    // MARK: - Keyboard & Scroll Handling

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard window.isKeyWindow, (window.firstResponder as? NSTextView)?.hasMarkedText() != true else {
            return event
        }

        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // Keep the grid being dragged stable until release or cancellation.
        if store.drag.isDragging {
            if modifiers.isEmpty && Int(event.keyCode) == kVK_Escape {
                pointerState = .idle
                store.escape()
            }
            return nil
        }
        if case .selecting(_, let initial) = pointerState {
            if event.keyCode == kVK_Escape {
                store.selectedIDs = initial
                store.selectionRect = nil
                pointerState = .idle
            }
            return nil
        }
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "a",
           !(window.firstResponder is NSTextView), !store.isRenamingFolder {
            store.selectedIndex = nil
            let ranges = store.activeRanges
            if ranges.indices.contains(store.currentPage) {
                store.selectedIDs = Set(store.items[ranges[store.currentPage]].map(\.id))
            }
            return nil
        }
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "f" {
            guard !store.isRenamingFolder else { return event }
            store.openFolderID = nil
            NotificationCenter.default.post(name: .focusDeckSearch, object: nil)
            return nil
        }
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "z",
           !(window.firstResponder is NSTextView), !store.isRenamingFolder,
           store.canUndoOrganization {
            store.undoOrganization()
            return nil
        }

        guard !store.isRenamingFolder else { return event }

        if modifiers.isEmpty {
            switch Int(event.keyCode) {
            case kVK_Escape:
                store.escape()
                return nil
            case kVK_PageDown:
                store.setPage(store.currentPage + 1, velocity: 1.8)
                return nil
            case kVK_PageUp:
                store.setPage(store.currentPage - 1, velocity: -1.8)
                return nil
            case kVK_DownArrow:
                store.moveSelection(store.columns)
                return nil
            case kVK_UpArrow:
                store.moveSelection(-store.columns)
                return nil
            case kVK_LeftArrow, kVK_RightArrow:
                if !store.query.isEmpty && store.selectedIndex == nil { return event }
                let step = Int(event.keyCode) == kVK_RightArrow ? 1 : -1
                store.moveSelection(step)
                return nil
            case kVK_Return, kVK_ANSI_KeypadEnter:
                if !store.selectedIDs.isEmpty {
                    let selection = store.items.filter { store.selectedIDs.contains($0.id) }
                    if selection.count == 1, let only = selection.first { store.activate(only) }
                    else if selection.allSatisfy({ $0.app != nil }) { store.openApps(selection.compactMap(\.app)) }
                    return nil
                }
                if store.selectedIndex == nil && !store.isSearching { return event }
                store.activateSelection()
                return nil
            default:
                break
            }
        }

        // If user starts typing while the search field isn't focused, focus it and seed the text.
        if !(window.firstResponder is NSTextView),
           !store.isBrowsingFolder,
           modifiers.subtracting(.shift).isEmpty,
           let chars = event.characters,
           let scalar = chars.unicodeScalars.first,
           !CharacterSet.controlCharacters.contains(scalar),
           !chars.isEmpty {
            store.query.append(chars)
            NotificationCenter.default.post(name: .focusDeckSearch, object: nil)
            return nil
        }

        return event
    }

    private func handleScroll(_ event: NSEvent) -> Bool {
        if settingsWindow != nil { return true }
        guard window.isVisible, store.isPaged, !store.isClosing, !store.drag.isActive,
              case .idle = pointerState else { return false }
        if event.type == .swipe {
            guard event.deltaX != 0, trackpadPage == nil else { return false }
            let step = event.deltaX < 0 ? 1 : -1
            store.setPage(store.currentPage + step, velocity: CGFloat(step) * 2.2)
            return true
        }

        if event.hasPreciseScrollingDeltas || !event.phase.isEmpty || !event.momentumPhase.isEmpty {
            handleTrackpad(dx: event.scrollingDeltaX, phase: event.phase,
                           momentum: event.momentumPhase, time: event.timestamp)
            return true
        }

        // Discrete mouse wheel notches are separate from two-finger scrolling.
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        let delta = abs(dx) >= abs(dy) ? dx : dy
        if delta != 0 && event.timestamp - lastWheelTime > 0.16 {
            let step = delta < 0 ? 1 : -1
            store.setPage(store.currentPage + step, velocity: CGFloat(step) * 2)
            lastWheelTime = event.timestamp
        }
        return true
    }

    // AppKit delivers two-finger motion as scrollWheel, including on systems
    // where the separate swipe gesture is reserved for switching Spaces.
    func handleTrackpad(dx: CGFloat, phase: NSEvent.Phase, momentum: NSEvent.Phase, time: TimeInterval) {
        guard momentum.isEmpty else {
            // A momentum stream can begin without a separate ended event.
            // Continue the release only once, never turn an extra page.
            if trackpadPage != nil { finishTrackpad(cancelled: false, time: time) }
            return
        }
        if phase.contains(.cancelled) {
            finishTrackpad(cancelled: true, time: time)
            return
        }
        if phase.contains(.began) || phase.contains(.changed) {
            scrollEndTask?.cancel()
            scrollEndTask = nil
        }
        if dx != 0 {
            if trackpadPage == nil || phase.contains(.began) || !store.swipe.isSwiping {
                trackpadPage = store.currentPage
                trackpadCount = store.pageCount
                wheelTravel = 0
                swipeVelocity = 0
                lastWheelTime = time - 1.0 / 60
                store.swipe.begin()
            }
            let dt = max(time - lastWheelTime, 0.004)
            let weight = 1 - exp(-dt / 0.032)
            swipeVelocity += weight * (dx / dt - swipeVelocity)
            lastWheelTime = time
            wheelTravel += dx
            let span = max(300, window.frame.width * 0.62)
            if let page = trackpadPage {
                store.swipe.track(wheelTravel / span, page: page, count: trackpadCount)
            }
        }
        if phase.contains(.ended) {
            finishTrackpad(cancelled: false, time: time)
        } else if phase.isEmpty, trackpadPage != nil {
            // Precise wheels and some drivers omit phase flags entirely.
            scrollEndTask?.cancel()
            scrollEndTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(65))
                guard !Task.isCancelled else { return }
                self?.finishTrackpad(cancelled: false, time: time)
            }
        }
    }

    private func finishTrackpad(cancelled: Bool, time: TimeInterval) {
        scrollEndTask?.cancel()
        scrollEndTask = nil
        guard let page = trackpadPage else { return }
        trackpadPage = nil
        guard store.swipe.isSwiping else { return }
        let span = max(300, window.frame.width * 0.62)
        let speed = time - lastWheelTime < 0.10 ? -swipeVelocity / span : 0
        let travel = -store.swipe.offset
        let projected = travel + min(max(speed * 0.16, -0.45), 0.45)
        let flick = abs(wheelTravel) >= 10 && abs(speed) >= 0.32 && travel * speed > 0
        if !cancelled && (abs(projected) >= 0.20 || flick) {
            store.setPage(page + (projected > 0 ? 1 : -1), velocity: speed)
        } else {
            store.cancelSwipe(velocity: speed)
        }
    }

}

private struct DockBackdrop: View {
    let store: DeckStore
    let crop: CGRect
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        DeckBackdrop(store: store, wallpaperFrame: crop)
            .overlay {
                Color.black.opacity(store.isBrowsingFolder ? 0.10 : 0)
                    .allowsHitTesting(false)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.26),
                               value: store.isBrowsingFolder)
            }
    }
}

private final class DeckWindow: NSWindow {
    var handleScroll: ((NSEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if (event.type == .scrollWheel || event.type == .swipe), handleScroll?(event) == true {
            return
        }
        super.sendEvent(event)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
