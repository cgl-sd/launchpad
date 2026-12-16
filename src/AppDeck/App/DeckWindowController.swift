import AppKit
import Carbon
import SwiftUI

@MainActor
final class DeckWindowController {
    let store = DeckStore()
    private let window = DeckWindow(
        contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true
    )
    private var previousApp: NSRunningApplication?
    private var previousPresentation: NSApplication.PresentationOptions?
    private var monitors: [Any] = []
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
        // Stay above the system menu bar so the borderless launcher covers it locally
        // without asking AppKit to hide the menu bar (which also hides the Dock).
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        if #available(macOS 15, *) {
            window.collectionBehavior.insert(.canJoinAllApplications)
        }
        store.dismiss = { [weak self] in self?.dismiss() }
        store.displayOptionsChanged = { [weak self] in
            guard let self, self.window.isVisible else { return }
            self.applyDisplayConfiguration()
        }
    }

    func show() {
        guard !window.isVisible else { return }
        let frontmost = NSWorkspace.shared.frontmostApplication
        previousApp = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : frontmost
        store.prepareToShow()
        window.contentView = Self.contentView(for: store)
        installEventMonitors()
        NSApp.activate()
        previousPresentation = NSApp.presentationOptions
        applyDisplayConfiguration()
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in
            guard self?.window.isVisible == true else { return }
            NotificationCenter.default.post(name: .focusDeckSearch, object: nil)
        }
    }

    static func contentView(for store: DeckStore) -> NSView {
        // Keep the live system blur outside the SwiftUI layer that draws the wallpaper.
        let backdrop = NSVisualEffectView()
        backdrop.blendingMode = .behindWindow
        backdrop.material = .hudWindow
        backdrop.state = .active
        backdrop.appearance = NSAppearance(named: .darkAqua)
        let hosting = NSHostingView(rootView: DeckView(store: store))
        hosting.sizingOptions = []
        hosting.frame = backdrop.bounds
        hosting.autoresizingMask = [.width, .height]
        backdrop.addSubview(hosting)
        return backdrop
    }

    private func applyDisplayConfiguration() {
        window.level = store.options.display == .fullScreen ? .statusBar : .modalPanel
        window.hasShadow = store.options.display == .window
        window.isMovableByWindowBackground = store.options.display == .window
        if store.options.display == .fullScreen {
            NSApp.presentationOptions = store.options.hideDock
                ? [.autoHideDock, .autoHideMenuBar] : []
        } else if let previousPresentation {
            NSApp.presentationOptions = previousPresentation
        }
        fitScreen()
    }

    func updateVisibleScreen() {
        if window.isVisible { fitScreen() }
    }

    private func fitScreen() {
        let pointed = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        guard let primary = NSScreen.screens.first else { return }
        let screen = store.options.displayScreen == .main ? primary : (pointed ?? primary)
        let available = screen.visibleFrame
        let size = NSSize(width: min(980, available.width * 0.86), height: min(710, available.height * 0.87))
        let centered = NSRect(
            x: available.midX - size.width / 2, y: available.midY - size.height / 2,
            width: size.width, height: size.height
        )
        let fullFrame = Self.fullScreenFrame(
            screenFrame: screen.frame, visibleFrame: screen.visibleFrame, hideDock: store.options.hideDock
        )
        window.setFrame(store.options.display == .fullScreen ? fullFrame : centered, display: window.isVisible)
        // Match the desktop crop even when a visible Dock shortens or shifts the window.
        store.wallpaperFrame = store.options.display == .fullScreen ? CGRect(
            x: screen.frame.minX - fullFrame.minX, y: fullFrame.maxY - screen.frame.maxY,
            width: screen.frame.width, height: screen.frame.height
        ) : nil
        updateWallpaper(for: screen)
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
        if window.isVisible {
            dismiss()
        } else {
            show()
        }
    }

    func dismiss(reactivatePrevious: Bool = true) {
        guard window.isVisible else { return }
        wallpaperTask?.cancel()
        wallpaperTask = nil
        window.orderOut(nil)
        window.contentView = nil
        window.setContentSize(NSSize(width: 1, height: 1))
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        if let previousPresentation {
            NSApp.presentationOptions = previousPresentation
            self.previousPresentation = nil
        }
        if reactivatePrevious && NSApp.isActive { previousApp?.activate() }
        previousApp = nil
    }

    private func installEventMonitors() {
        wheelTravel = 0
        wheelDidTurn = false
        lastWheelTime = 0
        swipeVelocity = 0

        let events: [(NSEvent.EventTypeMask, (NSEvent) -> NSEvent?)] = [
            (.keyDown, { [weak self] in self?.handleKey($0) }),
            (.leftMouseDown, { [weak self] event in
                // AppKit may cancel on the source icon without entering any drop delegate.
                if let self, self.store.draggingItemID != nil { self.store.clearDragState() }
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

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard window.isKeyWindow, (window.firstResponder as? NSTextView)?.hasMarkedText() != true else {
            return event
        }

        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "f" {
            store.openFolderID = nil
            NotificationCenter.default.post(name: .focusDeckSearch, object: nil)
            return nil
        }
        guard modifiers.isEmpty, !store.isRenamingFolder else { return event }

        switch Int(event.keyCode) {
        case kVK_Escape:
            store.escape()
            return nil
        case kVK_PageDown:
            store.setPage(store.currentPage + 1)
            return nil
        case kVK_PageUp:
            store.setPage(store.currentPage - 1)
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
            return event
        }
    }

    private func handleScroll(_ event: NSEvent) {
        guard window.isKeyWindow, store.isPaged, store.pageCount > 1 else { return }
        if store.draggingItemID != nil {
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            store.clearDragState()
        }
        if event.type == .swipe {
            if event.deltaX != 0 { store.setPage(store.currentPage + (event.deltaX < 0 ? 1 : -1)) }
            return
        }
        guard event.momentumPhase.isEmpty else { return }
        if event.hasPreciseScrollingDeltas && !event.phase.isEmpty {
            handleTrackpad(event)
            return
        }

        if event.phase.contains(.began) || event.timestamp - lastWheelTime > 0.32 {
            wheelTravel = 0
            wheelDidTurn = false
        }
        lastWheelTime = event.timestamp
        guard !wheelDidTurn else { return }
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        let delta = event.hasPreciseScrollingDeltas ? dx : (abs(dx) >= abs(dy) ? dx : dy)
        if event.hasPreciseScrollingDeltas && abs(dx) < abs(dy) * 0.9 { return }

        wheelTravel += delta
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 35 : 1
        guard abs(wheelTravel) >= threshold else { return }
        store.setPage(store.currentPage + (wheelTravel < 0 ? 1 : -1))
        wheelDidTurn = true
    }

    private func handleTrackpad(_ event: NSEvent) {
        let phase = event.phase
        if phase.contains(.began) {
            wheelTravel = 0
            swipeVelocity = 0
            lastWheelTime = event.timestamp
        }

        if phase.contains(.ended) || phase.contains(.cancelled) {
            let quickFlick = abs(wheelTravel) > 19
                && abs(swipeVelocity) > 280
                && wheelTravel * swipeVelocity > 0
                && event.timestamp - lastWheelTime < 0.11
            let farEnough = abs(store.swipeOffset) > 0.17
            let step = wheelTravel < 0 ? 1 : -1
            withAnimation(.snappy(duration: 0.30, extraBounce: 0)) {
                if !phase.contains(.cancelled), farEnough || quickFlick {
                    store.setPage(store.currentPage + step)
                }
                store.swipeOffset = 0
            }
            wheelTravel = 0
            return
        }

        let dx = event.scrollingDeltaX
        guard dx != 0, abs(dx) >= abs(event.scrollingDeltaY) * 0.9 || abs(wheelTravel) > 22 else { return }
        let interval = max(event.timestamp - lastWheelTime, 0.008)
        swipeVelocity = 0.56 * swipeVelocity + 0.44 * dx / interval
        lastWheelTime = event.timestamp
        wheelTravel += dx

        let atEdge = (wheelTravel > 0 && store.currentPage == 0)
            || (wheelTravel < 0 && store.currentPage == store.pageCount - 1)
        let distance = wheelTravel / max(300, window.frame.width * 0.70)
        store.swipeOffset = atEdge ? min(max(distance * 0.32, -0.11), 0.11) : min(max(distance, -0.96), 0.96)
    }
}

private final class DeckWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
