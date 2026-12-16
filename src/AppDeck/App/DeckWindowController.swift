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
            iconCenter: CGPoint,
            iconSize: CGFloat
        )
        case draggingTile
        case pressingBlank(start: CGPoint, inFolder: Bool)
        case swipingBlank(startX: CGFloat, lastX: CGFloat, lastTime: TimeInterval, velocity: CGFloat)
    }

    let store = DeckStore()
    private let window = DeckWindow(
        contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true
    )
    private var dockBackdrop: NSWindow?
    private var previousApp: NSRunningApplication?
    private var previousPresentation: NSApplication.PresentationOptions?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var pointerState: PointerInteraction = .idle
    private var wheelTravel: CGFloat = 0
    private var wheelDidTurn = false
    private var lastWheelTime: TimeInterval = 0
    private var swipeVelocity: CGFloat = 0
    private var wallpaperURL: URL?
    private var wallpaperTask: Task<Void, Never>?

    init() {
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
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if store.isClosing {
            store.isClosing = false
            window.ignoresMouseEvents = false
            withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 0.90)) {
                store.isPresented = true
            }
            fadeWindows(to: 1, duration: reduceMotion ? 0.10 : 0.24)
            return
        }
        guard !window.isVisible else { return }
        let frontmost = NSWorkspace.shared.frontmostApplication
        previousApp = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : frontmost
        store.prepareToShow()
        pointerState = .idle
        let presentation = store.showCount
        window.contentView = Self.contentView(for: store)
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
            withAnimation(reduced ? .easeOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 0.90)) {
                self.store.isPresented = true
            }
            self.fadeWindows(to: 1, duration: reduced ? 0.10 : 0.24)
        }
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
        window.setFrame(fullFrame, display: window.isVisible)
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

    private func updateWallpaper(for screen: NSScreen) {
        let url = store.options.useDesktopWallpaper && !store.options.frostedBackground
            ? NSWorkspace.shared.desktopImageURL(for: screen) : nil
        guard url != wallpaperURL || (url != nil && wallpaperTask == nil) else { return }
        wallpaperURL = url
        wallpaperTask?.cancel()
        guard let url else {
            wallpaperTask = nil
            store.desktopWallpaper = nil
            return
        }
        wallpaperTask = Task { [weak self] in
            let playback = await Task.detached(priority: .userInitiated) { DesktopWallpaperPlayback(url: url) }.value
            var nextWallpaperCheck = Date.now.addingTimeInterval(2)
            while !Task.isCancelled {
                guard let self, self.window.isVisible else { return }
                let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let update = await playback.update(dark: dark)
                guard !Task.isCancelled else { return }
                if let image = update.image { self.store.desktopWallpaper = image }
                if Date.now >= nextWallpaperCheck {
                    let currentScreen = self.window.screen ?? screen
                    if NSWorkspace.shared.desktopImageURL(for: currentScreen) != url {
                        self.updateWallpaper(for: currentScreen)
                        return
                    }
                    nextWallpaperCheck = Date.now.addingTimeInterval(2)
                }
                try? await Task.sleep(for: update.delay)
            }
        }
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
        store.clearDragState()
        wallpaperTask?.cancel()
        wallpaperTask = nil
        dockBackdrop?.orderOut(nil)
        dockBackdrop = nil
        window.orderOut(nil)
        window.contentView = nil
        store.isClosing = false
        window.ignoresMouseEvents = false
        window.setContentSize(NSSize(width: 1, height: 1))
        removeEventMonitors()
        if let previousPresentation {
            NSApp.presentationOptions = previousPresentation
            self.previousPresentation = nil
        }
        if reactivatePrevious && NSApp.isActive { previousApp?.activate() }
        previousApp = nil
    }

    private func removeEventMonitors() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
    }

    private func installEventMonitors() {
        removeEventMonitors()
        wheelTravel = 0
        wheelDidTurn = false
        lastWheelTime = 0
        swipeVelocity = 0
        pointerState = .idle

        // Enforce a crisp white insertion cursor whenever the search field editor activates.
        let editObserver = NotificationCenter.default.addObserver(
            forName: NSText.didBeginEditingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let textView = self?.window.firstResponder as? NSTextView else { return }
                textView.insertionPointColor = .white
            }
        }
        observers.append(editObserver)

        let events: [(NSEvent.EventTypeMask, (NSEvent) -> NSEvent?)] = [
            (.keyDown, { [weak self] in self?.handleKey($0) }),
            (.leftMouseDown, { [weak self] in self?.handleLeftMouseDown($0) }),
            (.leftMouseDragged, { [weak self] in self?.handleLeftMouseDragged($0) }),
            (.leftMouseUp, { [weak self] in self?.handleLeftMouseUp($0) }),
            (.mouseMoved, { [weak self] event in
                self?.recoverReleasedDragIfNeeded()
                return event
            }),
            ([.scrollWheel, .swipe], { [weak self] in
                self?.handleScroll($0)
                return $0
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

    private func handleLeftMouseDown(_ event: NSEvent) -> NSEvent? {
        guard window.isVisible, !store.isClosing, event.window === window else { return event }
        let pt = deckPoint(for: event)

        // Let the search bar & more button handle clicks natively, and ensure white cursor.
        if !store.isBrowsingFolder && store.searchBarFrame.insetBy(dx: -4, dy: -4).contains(pt) {
            let moreArea = pt.x >= store.searchBarFrame.maxX - 42
            if !moreArea {
                NotificationCenter.default.post(name: .focusDeckSearch, object: nil)
            }
            DispatchQueue.main.async { [weak self] in
                if let tv = self?.window.firstResponder as? NSTextView {
                    tv.insertionPointColor = .white
                }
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

        // Only intercept grid interactions in paged or folder mode; scroll mode uses ScrollView natively.
        guard store.isPaged else { return event }

        if store.isBrowsingFolder {
            if let hit = hitTestFolderTile(at: pt) {
                store.pressedItemID = hit.item.id
                pointerState = .pressingTile(
                    item: hit.item,
                    page: store.currentPage,
                    slot: hit.slot,
                    inFolder: true,
                    start: pt,
                    iconCenter: hit.iconCenter,
                    iconSize: hit.iconSize
                )
                return nil
            }
            if store.drag.folderTrayFrame.width > 0 && !store.drag.folderTrayFrame.contains(pt) {
                pointerState = .pressingBlank(start: pt, inFolder: true)
                return nil
            }
            return event
        }

        if let hit = hitTestHomeTile(at: pt) {
            store.pressedItemID = hit.item.id
            pointerState = .pressingTile(
                item: hit.item,
                page: store.currentPage,
                slot: hit.slot,
                inFolder: false,
                start: pt,
                iconCenter: hit.iconCenter,
                iconSize: hit.iconSize
            )
            return nil
        }

        pointerState = .pressingBlank(start: pt, inFolder: false)
        return nil
    }

    private func handleLeftMouseDragged(_ event: NSEvent) -> NSEvent? {
        guard window.isVisible, !store.isClosing else { return event }
        let pt = deckPoint(for: event)

        switch pointerState {
        case .idle:
            return event

        case .pressingTile(let item, let page, let slot, let inFolder, let start, let iconCenter, let iconSize):
            let distance = hypot(pt.x - start.x, pt.y - start.y)
            if distance >= 5 {
                store.pressedItemID = nil
                if store.canArrange && !store.isRenamingFolder {
                    pointerState = .draggingTile
                    store.drag.begin(
                        item: item,
                        inFolder: inFolder,
                        page: page,
                        slot: slot,
                        iconCenter: iconCenter,
                        pointer: start,
                        iconSize: iconSize
                    )
                    store.drag.updatePointer(pt, store: store)
                }
            }
            return nil

        case .draggingTile:
            store.drag.updatePointer(pt, store: store)
            return nil

        case .pressingBlank(let start, let inFolder):
            let dx = pt.x - start.x
            let dy = pt.y - start.y
            if !inFolder && store.isPaged && store.pageCount > 1 && abs(dx) >= 8 && abs(dx) >= abs(dy) * 0.65 {
                pointerState = .swipingBlank(
                    startX: start.x,
                    lastX: pt.x,
                    lastTime: event.timestamp,
                    velocity: 0
                )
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

        case .pressingTile(let item, _, _, _, let start, _, _):
            store.pressedItemID = nil
            pointerState = .idle
            if hypot(pt.x - start.x, pt.y - start.y) < 18 {
                store.activate(item)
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
                if inFolder {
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
        store.swipe.isSwiping = true
        store.swipe.offset = store.rubberBand(
            raw,
            atStart: store.currentPage == 0,
            atEnd: store.currentPage == store.pageCount - 1
        )
    }

    private func hitTestHomeTile(at pt: CGPoint) -> (item: DeckItem, slot: Int, iconCenter: CGPoint, iconSize: CGFloat)? {
        guard let metrics = store.drag.homeMetrics, store.drag.homeGridFrame.width > 0 else { return nil }
        let items = store.items
        let ranges = store.activeRanges
        let page = store.currentPage
        guard ranges.indices.contains(page) else { return nil }
        let slice = items[ranges[page]]
        return hitTestSlice(slice, at: pt, gridFrame: store.drag.homeGridFrame, metrics: metrics, inFolder: false)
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
                    y: center.y + half + (inFolder ? 6 : 1),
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
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "f" {
            store.openFolderID = nil
            NotificationCenter.default.post(name: .focusDeckSearch, object: nil)
            DispatchQueue.main.async { [weak self] in
                if let tv = self?.window.firstResponder as? NSTextView {
                    tv.insertionPointColor = .white
                }
            }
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
            DispatchQueue.main.async { [weak self] in
                if let tv = self?.window.firstResponder as? NSTextView {
                    tv.insertionPointColor = .white
                    tv.setSelectedRange(NSRange(location: tv.string.count, length: 0))
                }
            }
            return nil
        }

        return event
    }

    private func handleScroll(_ event: NSEvent) {
        guard window.isKeyWindow, store.isPaged, store.pageCount > 1, !store.drag.isActive else { return }
        if event.type == .swipe {
            if event.deltaX != 0 {
                let step = event.deltaX < 0 ? 1 : -1
                store.setPage(store.currentPage + step, velocity: CGFloat(step) * 2.2)
            }
            return
        }
        guard event.momentumPhase.isEmpty else { return }
        if event.hasPreciseScrollingDeltas && !event.phase.isEmpty {
            handleTrackpad(event)
            return
        }

        if event.phase.contains(.began) || event.timestamp - lastWheelTime > 0.28 {
            wheelTravel = 0
            wheelDidTurn = false
        }
        lastWheelTime = event.timestamp
        guard !wheelDidTurn else { return }
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        let delta = event.hasPreciseScrollingDeltas ? dx : (abs(dx) >= abs(dy) ? dx : dy)
        if event.hasPreciseScrollingDeltas && abs(dx) < abs(dy) * 0.85 { return }

        wheelTravel += delta
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 28 : 1
        guard abs(wheelTravel) >= threshold else { return }
        let step = wheelTravel < 0 ? 1 : -1
        store.setPage(store.currentPage + step, velocity: CGFloat(step) * 2.0)
        wheelDidTurn = true
    }

    private func handleTrackpad(_ event: NSEvent) {
        let phase = event.phase
        let pageSpan = max(300, window.frame.width * 0.62)
        if phase.contains(.began) {
            wheelTravel = 0
            swipeVelocity = 0
            lastWheelTime = event.timestamp
            store.swipe.isSwiping = true
        }

        if phase.contains(.ended) || phase.contains(.cancelled) {
            let quickFlick = abs(wheelTravel) > 10
                && abs(swipeVelocity) > 180
                && wheelTravel * swipeVelocity > 0
                && event.timestamp - lastWheelTime < 0.14
            let farEnough = abs(store.swipe.offset) > 0.14
            let step = wheelTravel < 0 ? 1 : -1
            let pageVelocity = min(max(-swipeVelocity / pageSpan, -6.5), 6.5)
            if !phase.contains(.cancelled), farEnough || quickFlick {
                store.setPage(store.currentPage + step, velocity: pageVelocity)
            } else {
                store.cancelSwipe(velocity: pageVelocity)
            }
            wheelTravel = 0
            return
        }

        let dx = event.scrollingDeltaX
        guard dx != 0, abs(dx) >= abs(event.scrollingDeltaY) * 0.80 || abs(wheelTravel) > 16 else { return }
        let interval = max(event.timestamp - lastWheelTime, 0.004)
        swipeVelocity = 0.55 * swipeVelocity + 0.45 * dx / interval
        lastWheelTime = event.timestamp
        wheelTravel += dx

        let raw = wheelTravel / pageSpan
        store.swipe.isSwiping = true
        store.swipe.offset = store.rubberBand(
            raw,
            atStart: store.currentPage == 0,
            atEnd: store.currentPage == store.pageCount - 1
        )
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
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
