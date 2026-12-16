import Foundation

/// Manual pages have explicit boundaries. A page can shrink without pulling
/// anything back from the next page. The flat order remains compatible with v1.
struct DeckPages {
    private(set) var groups: [[String]]
    let capacity: Int

    init(items: [DeckItem], ranges: [Range<Int>], capacity: Int) {
        self.capacity = capacity
        groups = ranges.map { items[$0].map(\.id) }
    }

    static func ranges(count: Int, capacity: Int, starts: Set<Int> = []) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var start = 0
        for index in 0..<count where index - start == capacity || (index > start && starts.contains(index)) {
            result.append(start..<index)
            start = index
        }
        result.append(start..<count)
        return result
    }

    func page(of id: String) -> Int? {
        groups.firstIndex { $0.contains(id) }
    }

    mutating func remove(_ id: String) {
        guard let page = page(of: id) else { return }
        groups[page].removeAll { $0 == id }
    }

    mutating func replace(_ id: String, with replacements: [String]) {
        guard let page = page(of: id), let slot = groups[page].firstIndex(of: id) else { return }
        groups[page].replaceSubrange(slot...slot, with: replacements)
        pushOverflow(from: page)
    }

    /// Resolve the destination before dropping any empty source page.
    mutating func move(_ id: String, to page: Int, before anchor: String? = nil) {
        guard (0...groups.count).contains(page) else { return }
        if page == groups.count { groups.append([]) }
        remove(id)
        let slot = anchor.flatMap { groups[page].firstIndex(of: $0) } ?? groups[page].count
        groups[page].insert(id, at: min(slot, capacity - 1))
        pushOverflow(from: page)
    }

    /// Keep the selection together on the destination whenever it fits.
    mutating func move(_ ids: [String], to page: Int, slot: Int?) {
        guard !ids.isEmpty, (0...groups.count).contains(page) else { return }
        if page == groups.count { groups.append([]) }
        let moving = Set(ids)
        for i in groups.indices { groups[i].removeAll { moving.contains($0) } }
        let limit = min(groups[page].count, max(0, capacity - ids.count))
        groups[page].insert(contentsOf: ids, at: min(max(0, slot ?? limit), limit))
        pushOverflow(from: page)
    }

    mutating func reorderContinuous(_ ids: [String], slot: Int) {
        let moving = Set(ids)
        var flat = groups.joined().filter { !moving.contains($0) }
        flat.insert(contentsOf: ids, at: min(flat.count, max(0, slot)))
        var index = 0
        for i in groups.indices {
            let end = index + groups[i].count
            groups[i] = Array(flat[index..<end])
            index = end
        }
    }

    private mutating func pushOverflow(from start: Int) {
        var page = start
        while groups[page].count > capacity {
            let overflow = groups[page].dropFirst(capacity)
            groups[page].removeLast(overflow.count)
            page += 1
            if page == groups.count { groups.append([]) }
            groups[page].insert(contentsOf: overflow, at: 0)
        }
    }
}
