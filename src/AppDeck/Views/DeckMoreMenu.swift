import AppKit
import Observation

@MainActor
private final class DeckMenuItemTarget: NSObject {
    let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    @objc func performAction() {
        handler()
    }
}

@MainActor
final class DeckMoreMenuController {
    static let shared = DeckMoreMenuController()

    private var targets: [DeckMenuItemTarget] = []

    private init() {}

    func show(store: DeckStore) {
        let menu = makeMenu(store: store)
        let pointer = NSEvent.mouseLocation
        let anchor = NSPoint(x: pointer.x - 12, y: pointer.y - 20)
        menu.popUp(positioning: nil, at: anchor, in: nil)
        targets.removeAll()
    }

    func makeMenu(store: DeckStore) -> NSMenu {
        targets.removeAll()
        let menu = NSMenu(title: "")
        menu.appearance = store.menuAppearance
        menu.autoenablesItems = false

        let settings = item(
            title: "设置", image: "gearshape", key: ",", modifiers: [.command]
        ) {
            store.showSettings?(.general)
        }
        menu.addItem(settings)
        menu.addItem(.separator())

        let sorting = submenuItem(title: "排序方式", subtitle: store.options.sort.title) { [self] submenu in
            for sort in DeckSort.allCases {
                let entry = item(title: sort.title, state: store.options.sort == sort ? .on : .off) {
                    store.options.sort = sort
                }
                submenu.addItem(entry)
            }
            if store.options.sort != .manual {
                submenu.addItem(.separator())
                submenu.addItem(item(
                    title: "反转顺序",
                    state: store.options.reverseSort ? .on : .off
                ) {
                    store.options.reverseSort.toggle()
                })
            }
        }
        menu.addItem(sorting)
        menu.addItem(.separator())

        let display = submenuItem(title: "显示模式", subtitle: store.options.dockDisplayMode.title) { [self] submenu in
            for mode in DisplayMode.allCases {
                submenu.addItem(item(title: mode.title, state: store.options.dockDisplayMode == mode ? .on : .off) {
                    store.options.dockDisplayMode = mode
                })
            }
        }
        menu.addItem(display)

        let browsing = submenuItem(title: "浏览样式") { [self] submenu in
            for mode in BrowsingMode.allCases {
                submenu.addItem(item(title: mode.title, state: store.options.browsing == mode ? .on : .off) {
                    store.options.browsing = mode
                })
            }
        }
        menu.addItem(browsing)
        menu.addItem(.separator())

        menu.addItem(item(title: "自动整理") { store.organize() })
        if store.canUndoOrganization {
            menu.addItem(item(title: "撤销自动整理") { store.undoOrganization() })
        }
        menu.addItem(item(title: "自动补位", state: store.options.autoFill ? .on : .off) {
            store.options.autoFill.toggle()
        })
        menu.addItem(item(title: "隐藏的应用") { store.showSettings?(.apps) })
        menu.addItem(.separator())

        menu.addItem(item(title: "检查更新…") { UpdateChecker.shared.checkInLauncher() })
        menu.addItem(item(title: "重启") { store.restart?() })
        menu.addItem(item(
            title: "退出 Launchpad", key: "q", modifiers: [.command]
        ) {
            NSApp.terminate(nil)
        })
        for entry in menu.items { entry.submenu?.appearance = menu.appearance }
        return menu
    }

    private func item(
        title: String, image: String? = nil, key: String = "",
        modifiers: NSEvent.ModifierFlags = [], state: NSControl.StateValue = .off,
        action: @escaping () -> Void
    ) -> NSMenuItem {
        let target = DeckMenuItemTarget(action)
        targets.append(target)
        let entry = NSMenuItem(title: NSLocalizedString(title, comment: ""), action: #selector(DeckMenuItemTarget.performAction), keyEquivalent: key)
        entry.keyEquivalentModifierMask = modifiers
        entry.target = target
        entry.state = state
        entry.isEnabled = true
        if let image {
            entry.image = NSImage(systemSymbolName: image, accessibilityDescription: nil)
        }
        return entry
    }

    private func submenuItem(
        title: String, subtitle: String? = nil,
        configure: (NSMenu) -> Void
    ) -> NSMenuItem {
        let entry = NSMenuItem(title: NSLocalizedString(title, comment: ""), action: nil, keyEquivalent: "")
        if let subtitle, #available(macOS 14.4, *) {
            entry.subtitle = subtitle
        }
        let submenu = NSMenu(title: entry.title)
        submenu.autoenablesItems = false
        configure(submenu)
        entry.submenu = submenu
        return entry
    }
}
