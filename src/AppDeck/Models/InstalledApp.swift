import Foundation

struct InstalledApp: Identifiable, Sendable, Equatable, Codable {
    let id: String
    let name: String
    let url: URL
    let searchTerms: [String]
    let added: Date
    let iconURL: URL?
    var category: AppCategory?

    func score(for query: String) -> Int? {
        let words = query.split(whereSeparator: \.isWhitespace)
        if name.compare(query, options: [.caseInsensitive, .diacriticInsensitive], locale: .current) == .orderedSame {
            return 4 * words.count + 1
        }

        var score = 0
        for word in words {
            let value = String(word)
            if name.localizedCaseInsensitiveCompare(value) == .orderedSame {
                score += 4
            } else if let match = name.range(of: value, options: [.anchored, .caseInsensitive, .diacriticInsensitive], locale: .current),
                      !match.isEmpty {
                score += 3
            } else if name.localizedStandardContains(value) {
                score += 2
            } else if searchTerms.contains(where: { $0.localizedStandardContains(value) }) {
                score += 1
            } else {
                return nil
            }
        }
        return score
    }
}

struct AppFolder: Identifiable, Codable, Equatable {
    let id: String
    var name: String
    var appIDs: [String]
    var autoCategory: AppCategory?
}

struct Arrangement: Codable, Equatable {
    var order: [String] = []
    var folders: [AppFolder] = []
    // IDs at the beginning of each page after the first. Absent in older backups.
    var pageStarts: [String]?
    var appNames: [String: String]?

    func nextFolderName() -> String {
        let taken = Set(folders.map { $0.name.lowercased() })
        var number = 1
        while true {
            let name = String(localized: "Untitled Folder \(number)")
            if !taken.contains(name.lowercased()) { return name }
            number += 1
        }
    }

    // Old layouts have no flag distinguishing a default title from a custom one.
    // Only replace repeated legacy defaults, in the saved grid order.
    @discardableResult
    mutating func numberDuplicateDefaultFolders() -> Bool {
        let duplicates = ["新建文件夹", "New Folder"].filter { name in
            folders.lazy.filter { $0.name == name }.prefix(2).count == 2
        }
        guard !duplicates.isEmpty else { return false }
        let legacy = folders.indices.filter { duplicates.contains(folders[$0].name) }
        let indices = Dictionary(uniqueKeysWithValues: legacy.map { (folders[$0].id, $0) })
        for id in order {
            guard let index = indices[id] else { continue }
            folders[index].name = nextFolderName()
        }
        return true
    }

    var isValid: Bool {
        guard Set(order).count == order.count,
              Set(folders.map(\.id)).count == folders.count else { return false }
        if let pageStarts {
            guard Set(pageStarts).count == pageStarts.count,
                  Set(pageStarts).isSubset(of: Set(order)) else { return false }
        }
        let grouped = folders.flatMap(\.appIDs)
        return Set(grouped).count == grouped.count
            && Set(grouped).isDisjoint(with: order)
            && folders.allSatisfy { order.contains($0.id) && $0.id.hasPrefix("folder:") }
    }
}

enum DeckItem: Identifiable, Equatable {
    case app(InstalledApp)
    case folder(AppFolder, [InstalledApp])

    var app: InstalledApp? {
        if case .app(let app) = self { return app }
        return nil
    }

    var id: String {
        switch self {
        case .app(let app): app.id
        case .folder(let folder, _): folder.id
        }
    }

    var name: String {
        switch self {
        case .app(let app): app.name
        case .folder(let folder, _): folder.name
        }
    }
}
