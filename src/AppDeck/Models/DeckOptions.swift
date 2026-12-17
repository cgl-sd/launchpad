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

    init() {}

    private enum CodingKeys: String, CodingKey {
        case display, browsing, density, sort, reverseSort, displayScreen, corner, showNames
        case iconScale, preferredColumns, preferredRows, fillsPageGaps, frostedBackground
        case usesWallpaper, wallpaperDim, wallpaperOpacityAmount, hidesDock, backgroundOpacity
        case showHiddenInSearch, clickOutsideToClose, rememberPage, extraSources, shortcut
    }

    // Options are saved independently from the layout. Each field decodes on its
    // own so one unknown enum, wrong type or out-of-range number only falls back
    // for that field instead of replacing every other valid setting.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        display = Self.value(DisplayMode.self, from: container, forKey: .display) ?? .withDock
        browsing = Self.value(BrowsingMode.self, from: container, forKey: .browsing) ?? .pages
        density = Self.value(DeckDensity.self, from: container, forKey: .density) ?? .comfortable
        sort = Self.value(DeckSort.self, from: container, forKey: .sort) ?? .manual
        reverseSort = Self.value(Bool.self, from: container, forKey: .reverseSort) ?? false
        displayScreen = Self.value(DeckScreen.self, from: container, forKey: .displayScreen) ?? .pointer
        corner = Self.value(HotCorner.self, from: container, forKey: .corner) ?? .off
        showNames = Self.value(Bool.self, from: container, forKey: .showNames) ?? true
        iconScale = Self.clamped(Self.value(Double.self, from: container, forKey: .iconScale), to: 0.72...1.26)
        preferredColumns = Self.clampedOverride(
            Self.value(Int.self, from: container, forKey: .preferredColumns), to: 1...9
        )
        preferredRows = Self.clampedOverride(
            Self.value(Int.self, from: container, forKey: .preferredRows), to: 1...5
        )
        fillsPageGaps = Self.value(Bool.self, from: container, forKey: .fillsPageGaps)
        frostedBackground = Self.value(Bool.self, from: container, forKey: .frostedBackground) ?? false
        usesWallpaper = Self.value(Bool.self, from: container, forKey: .usesWallpaper)
        wallpaperDim = Self.clamped(Self.value(Double.self, from: container, forKey: .wallpaperDim), to: 0.05...0.7)
        wallpaperOpacityAmount = Self.clamped(
            Self.value(Double.self, from: container, forKey: .wallpaperOpacityAmount), to: 0...1
        )
        hidesDock = Self.value(Bool.self, from: container, forKey: .hidesDock)
        backgroundOpacity = Self.clamped(
            Self.value(Double.self, from: container, forKey: .backgroundOpacity), to: 0.30...0.95
        ) ?? 0.82
        showHiddenInSearch = Self.value(Bool.self, from: container, forKey: .showHiddenInSearch) ?? false
        clickOutsideToClose = Self.value(Bool.self, from: container, forKey: .clickOutsideToClose) ?? true
        rememberPage = Self.value(Bool.self, from: container, forKey: .rememberPage) ?? true
        extraSources = Self.uniqueSources(Self.decodeSources(from: container))
        shortcut = Self.value(DeckShortcut.self, from: container, forKey: .shortcut)
    }

    /// Decode a single field; a wrong type or unknown value yields nil so only
    /// that field falls back to its default.
    private static func value<T: Decodable>(
        _ type: T.Type, from container: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys
    ) -> T? {
        try? container.decodeIfPresent(type, forKey: key)
    }

    private static func clamped(_ value: Double?, to range: ClosedRange<Double>) -> Double? {
        guard let value, value.isFinite else { return nil }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    /// A positive override is kept inside the range the Settings steppers
    /// expose; `0` (and a missing key) mean automatic sizing.
    private static func clampedOverride(_ value: Int?, to range: ClosedRange<Int>) -> Int? {
        guard let value, value != 0 else { return nil }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    private static func decodeSources(from container: KeyedDecodingContainer<CodingKeys>) -> [URL] {
        guard let entries = value([LossyURL].self, from: container, forKey: .extraSources) else { return [] }
        return entries.compactMap(\.url)
    }

    /// Keep the first occurrence of each source folder so duplicates from old
    /// or hand-edited settings never make the catalog scan the same place twice.
    private static func uniqueSources(_ sources: [URL]) -> [URL] {
        var seen = Set<String>()
        return sources.filter { url in
            let standardized = url.standardizedFileURL
            // `standardizedFileURL` keeps a trailing slash, so compare the path
            // as well to treat `/tmp/src` and `/tmp/src/` as the same folder.
            let key = standardized.isFileURL ? standardized.path : standardized.absoluteString
            return seen.insert(key).inserted
        }
    }

    private struct LossyURL: Decodable {
        let url: URL?

        init(from decoder: Decoder) throws {
            url = try? decoder.singleValueContainer().decode(URL.self)
        }
    }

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
