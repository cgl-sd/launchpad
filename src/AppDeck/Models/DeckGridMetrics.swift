import CoreGraphics

struct DeckGridMetrics: Equatable {
    let columns: Int
    let rows: Int
    let rowHeight: CGFloat
    let iconSize: CGFloat
    let tileWidth: CGFloat

    var capacity: Int { columns * rows }

    // Allow for the five-point tile inset and the label below the artwork.
    func searchHighlightPadding(showNames: Bool) -> CGFloat {
        let verticalSpace = rowHeight - 5 - iconSize - (showNames ? 20 : 0)
        return max(0, min(iconSize * 0.108, (tileWidth - iconSize) / 2 - 1, verticalSpace / 2))
    }

    init(
        size: CGSize, iconSize preferredSize: CGFloat, columnWidth: CGFloat,
        folder: Bool = false, preferredColumns: Int = 0, preferredRows: Int = 0,
        preferredRowHeight: CGFloat? = nil
    ) {
        iconSize = min(preferredSize, max(30, size.height - 32))
        let availableColumns = Int(
            (size.width + 0.5) / max(1, preferredColumns == 0 ? columnWidth : iconSize + 18)
        )
        let targetRowHeight = folder ? iconSize + 37 : iconSize + 32
        let availableRows = Int(size.height / max(1, targetRowHeight))
        let columnsLimit = preferredColumns == 0 ? (folder ? 6 : 9) : min(9, preferredColumns)
        let rowsLimit = preferredRows == 0 ? (folder ? 4 : 5) : min(5, preferredRows)
        let resolvedColumns = max(1, min(columnsLimit, availableColumns))
        let resolvedRows = max(1, min(rowsLimit, availableRows))
        columns = resolvedColumns
        rows = resolvedRows
        let fittedHeight = size.height / CGFloat(resolvedRows)
        rowHeight = max(1, preferredRowHeight.map { min($0, fittedHeight) } ?? fittedHeight)
        tileWidth = max(1, size.width / CGFloat(resolvedColumns))
    }
}
