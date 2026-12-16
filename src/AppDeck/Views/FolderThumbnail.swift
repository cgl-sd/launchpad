import SwiftUI

struct DeckFolderFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] { [:] }

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newer in newer })
    }
}

struct DeckArtwork: View {
    let item: DeckItem
    let size: CGFloat
    let accent: Color

    var body: some View {
        switch item {
        case .app(let app): AppIconView(app: app)
        case .folder(_, let apps): FolderThumbnail(apps: apps, size: size, accent: accent)
        }
    }
}

struct AppIconView: View {
    let app: InstalledApp
    var miniature = false
    var displaySize: CGFloat?
    @Environment(\.displayScale) private var scale

    var body: some View {
        let pixels = displaySize.map { Int(($0 * scale).rounded()) }
        if let icon = AppIcons.image(for: app, miniature: miniature, pixels: pixels) {
            Image(decorative: icon, scale: 2)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
        } else {
            Image(systemName: "app")
                .resizable()
                .scaledToFit()
                .padding(4)
                .foregroundStyle(.secondary)
        }
    }
}

struct FolderThumbnail: View {
    static let capacity = 9

    let apps: [InstalledApp]
    let size: CGFloat
    let accent: Color
    var folderID: String?
    var hiddenAppID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Exact miniature icon rectangle inside `container` for 3x3 index `0..<9`.
    static func miniatureRect(at index: Int, in container: CGRect) -> CGRect {
        let size = container.width
        let mini = size * 0.222
        let spacing = size * 0.03165
        let gridSide = 3 * mini + 2 * spacing
        let originX = container.midX - gridSide / 2
        let originY = container.midY - gridSide / 2
        let col = CGFloat(index % 3)
        let row = CGFloat(index / 3)
        return CGRect(
            x: originX + col * (mini + spacing),
            y: originY + row * (mini + spacing),
            width: mini,
            height: mini
        )
    }

    var body: some View {
        let miniature = size * 0.222
        let spacing = size * 0.03165
        let preview = apps.prefix(Self.capacity)
        FolderGlassSurface(radius: size * 0.23)
            .padding(1)
            .overlay {
                if preview.isEmpty {
                    Image(systemName: "folder").foregroundStyle(accent)
                } else {
                    Grid(alignment: .topLeading, horizontalSpacing: spacing, verticalSpacing: spacing) {
                        ForEach(0..<3) { row in
                            GridRow {
                                ForEach(0..<3) { column in
                                    let index = row * 3 + column
                                    Group {
                                        if index < preview.count {
                                            let app = preview[index]
                                            AppIconView(app: app, miniature: true)
                                                .opacity(hiddenAppID == app.id ? 0 : 1)
                                                .id(app.id)
                                                .transition(
                                                    reduceMotion ? .identity
                                                        : .scale(scale: 0.68).combined(with: .opacity)
                                                )
                                        } else {
                                            Color.clear
                                        }
                                    }
                                    .frame(width: miniature, height: miniature)
                                }
                            }
                        }
                    }
                }
            }
            .background {
                if let folderID {
                    GeometryReader { geometry in
                        Color.clear.preference(
                            key: DeckFolderFramesKey.self,
                            value: [folderID: geometry.frame(in: .named("deckRoot"))]
                        )
                    }
                }
            }
            .animation(
                reduceMotion ? nil : .snappy(duration: 0.28, extraBounce: 0.10),
                value: apps.map(\.id)
            )
    }
}
