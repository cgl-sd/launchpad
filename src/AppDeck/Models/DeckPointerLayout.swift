import CoreGraphics

struct DeckPointerLayout: Equatable {
    static let coordinateSpace = "LaunchpadPointerSurface"
    let viewport: CGRect
    let content: CGRect
    let metrics: DeckGridMetrics
    var showsNames = true

    struct Slot {
        let index: Int
        let center: CGPoint
        let dropPosition: DeckStore.DropPosition
    }

    func slot(at point: CGPoint, strict: Bool, canMerge: Bool = true) -> Slot? {
        guard viewport.contains(point), metrics.columns > 0 else { return nil }
        let nominalWidth = metrics.tileWidth * CGFloat(metrics.columns) + CGFloat(metrics.columns - 1) * 4
        let scale = viewport.width / max(1, nominalWidth)
        let tileWidth = max(1, metrics.tileWidth * scale)
        let stride = tileWidth + 4 * scale
        let rowHeight = max(1, (metrics.rowHeight - 5) * scale)
        let iconSize = metrics.iconSize * scale
        let x = point.x - viewport.minX
        let y = point.y - content.minY
        guard y >= 0 else { return nil }
        let column = min(Int(x / stride), metrics.columns - 1)
        let row = Int(y / rowHeight)
        let inTileX = x - CGFloat(column) * stride
        let center = CGPoint(x: viewport.minX + CGFloat(column) * stride + tileWidth / 2,
                             y: content.minY + ((CGFloat(row) + 0.5) * rowHeight) - (showsNames ? 9.5 * scale : 0))
        let hit = CGRect(x: center.x - iconSize / 2, y: center.y - iconSize / 2,
                         width: iconSize, height: iconSize)
        if strict && !hit.contains(point) { return nil }
        let overIcon = hit.insetBy(dx: -4, dy: -4).contains(point)
        return Slot(index: row * metrics.columns + column, center: center,
                    dropPosition: .at(inTileX, width: tileWidth, canMerge: canMerge && overIcon))
    }
}

struct DeckDragPreview {
    let item: DeckItem
    var point: CGPoint
    let iconSize: CGFloat
}

struct DeckDropTarget: Equatable {
    let id: String
    let position: DeckStore.DropPosition
}
