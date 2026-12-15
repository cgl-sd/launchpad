import CoreGraphics

struct DeckGridMetrics: Equatable {
    let columns: Int
    let rows: Int
    let rowHeight: CGFloat
    let iconSize: CGFloat
    let tileWidth: CGFloat

    var capacity: Int { columns * rows }

    init(
        size: CGSize, iconSize preferredSize: CGFloat, columnWidth: CGFloat,
        folder: Bool = false, preferredColumns: Int = 0, preferredRows: Int = 0
    ) {
        iconSize = min(preferredSize, max(30, size.height - 32))
        let availableColumns = Int(size.width / max(1, preferredColumns == 0 ? columnWidth : iconSize + 18))
        let availableRows = Int(size.height / (iconSize + 31))
        let columnsLimit = preferredColumns == 0 ? (folder ? 6 : 9) : min(9, preferredColumns)
        let rowsLimit = preferredRows == 0 ? (folder ? 4 : 5) : min(5, preferredRows)
        columns = max(1, min(columnsLimit, availableColumns))
        rows = max(1, min(rowsLimit, availableRows))
        rowHeight = max(1, size.height / CGFloat(rows))
        tileWidth = max(1, (size.width - CGFloat(columns - 1) * 4) / CGFloat(columns))
    }
}
