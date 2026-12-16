import Foundation

struct InstalledApp: Identifiable, Sendable, Equatable, Codable {
    let id: String
    let name: String
    let url: URL
    let searchTerms: [String]
    let added: Date
    let iconURL: URL?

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
}

struct Arrangement: Codable {
    var order: [String] = []
    var folders: [AppFolder] = []
    // IDs at the beginning of each page after the first. Absent in older backups.
    var pageStarts: [String]?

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
