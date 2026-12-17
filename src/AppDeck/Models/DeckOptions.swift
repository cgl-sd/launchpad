import Foundation

enum DisplayMode: String, CaseIterable, Identifiable, Codable {
    case withDock, withoutDock
    var id: Self { self }
    var title: String {
        switch self {
        case .withDock: String(localized: "Include Dock")
        case .withoutDock: String(localized: "Hide Dock")
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "withoutDock": self = .withoutDock
        default: self = .withDock
        }
    }
}

enum BrowsingMode: String, CaseIterable, Identifiable, Codable {
    case pages, scroll
    var id: Self { self }
    var title: String {
        switch self {
        case .pages: String(localized: "Pages")
        case .scroll: String(localized: "Scroll")
        }
    }
}

enum DeckSort: String, CaseIterable, Identifiable, Codable {
    case manual, name, added, recent, frequent
    var id: Self { self }
    var title: String {
        switch self {
        case .manual: String(localized: "Custom")
        case .name: String(localized: "Name")
        case .added: String(localized: "Date added")
        case .recent: String(localized: "Last opened")
        case .frequent: String(localized: "Launch count")
        }
    }
}

enum DeckDensity: String, CaseIterable, Identifiable, Codable {
    case comfortable, compact, large
    var id: Self { self }
    var title: String {
        switch self {
        case .comfortable: String(localized: "Comfortable")
        case .compact: String(localized: "Compact")
        case .large: String(localized: "Large icons")
        }
    }

    var columnWidth: CGFloat {
        switch self {
        case .comfortable: 183.75
        case .compact: 116
        case .large: 171
        }
    }

    var iconSize: CGFloat {
        switch self {
        case .comfortable: 79
        case .compact: 70
        case .large: 96
        }
    }
}

enum DeckScreen: String, CaseIterable, Identifiable, Codable {
    case pointer, main
    var id: Self { self }
    var title: String {
        switch self {
        case .pointer: String(localized: "Screen under pointer")
        case .main: String(localized: "Main display")
        }
    }
}

enum HotCorner: String, CaseIterable, Identifiable, Codable {
    case off, topLeft, topRight, bottomLeft, bottomRight
    var id: Self { self }
    var title: String {
        switch self {
        case .off: String(localized: "Off")
        case .topLeft: String(localized: "Top left")
        case .topRight: String(localized: "Top right")
        case .bottomLeft: String(localized: "Bottom left")
        case .bottomRight: String(localized: "Bottom right")
        }
    }

    func contains(_ point: CGPoint, in bounds: CGRect) -> Bool {
        let left = point.x < bounds.minX + 5
        let right = point.x >= bounds.maxX - 5
        let top = point.y >= bounds.maxY - 5
        let bottom = point.y < bounds.minY + 5
        return switch self {
        case .off: false
        case .topLeft: left && top
        case .topRight: right && top
        case .bottomLeft: left && bottom
        case .bottomRight: right && bottom
        }
    }
}

struct DeckOptions: Codable {
    var display = DisplayMode.withDock
    var browsing = BrowsingMode.pages
    var density = DeckDensity.comfortable
    var sort = DeckSort.manual
    var reverseSort = false
    var displayScreen = DeckScreen.pointer
    var corner = HotCorner.off
    var showNames = true
    var iconScale: Double?
    var preferredColumns: Int?
    var preferredRows: Int?
    private var fillsPageGaps: Bool?
    var frostedBackground = false
    var usesWallpaper: Bool?
    var wallpaperDim: Double?
    var wallpaperOpacityAmount: Double?
    var hidesDock: Bool?
    var backgroundOpacity = 0.82
    var showHiddenInSearch = false
    var clickOutsideToClose = true
    var rememberPage = true
    var extraSources: [URL] = []
    var shortcut: DeckShortcut?

    // Older installations keep their manual page breaks until they opt in.
    var autoFill: Bool {
        get { fillsPageGaps ?? false }
        set { fillsPageGaps = newValue }
    }

    var iconScaleValue: Double {
        get { iconScale ?? 1 }
        set { iconScale = newValue }
    }

    var columnOverride: Int {
        get { preferredColumns ?? 0 }
        set { preferredColumns = newValue == 0 ? nil : newValue }
    }

    var rowOverride: Int {
        get { preferredRows ?? 0 }
        set { preferredRows = newValue == 0 ? nil : newValue }
    }

    var hideDock: Bool {
        get { hidesDock ?? (display == .withoutDock) }
        set {
            hidesDock = newValue
            display = newValue ? .withoutDock : .withDock
        }
    }

    var dockDisplayMode: DisplayMode {
        get { hideDock ? .withoutDock : .withDock }
        set { hideDock = (newValue == .withoutDock) }
    }

    var useDesktopWallpaper: Bool {
        get { usesWallpaper ?? true }
        set { usesWallpaper = newValue }
    }

    var wallpaperDimming: Double {
        get { wallpaperDim ?? 0.24 }
        set { wallpaperDim = newValue }
    }

    var wallpaperOpacity: Double {
        get { wallpaperOpacityAmount ?? 0.97 }
        set { wallpaperOpacityAmount = newValue }
    }
}

struct DeckShortcut: Codable {
    let keyCode: UInt32
    let modifiers: UInt32
    let label: String
}

struct AppUsage: Codable {
    var launches = 0
    var lastOpened = Date.distantPast
}

struct LayoutBackup: Codable {
    let version: Int
    let arrangement: Arrangement
    let hiddenIDs: Set<String>
}
