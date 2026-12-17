import SwiftUI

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
    @State private var loadedImage: CGImage?
    @State private var loadedRequestKey: String?

    var body: some View {
        let pixels = displaySize.map { Int(($0 * scale).rounded()) }
        let requestKey = "\(miniature)|\(pixels ?? 0)|\(app.url.path)"
        let icon = AppIcons.cachedImage(for: app, miniature: miniature, pixels: pixels)
            ?? (loadedRequestKey == requestKey ? loadedImage : nil)
        Group {
            if let icon {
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
        .task(id: requestKey) {
            if let cached = AppIcons.cachedImage(for: app, miniature: miniature, pixels: pixels) {
                loadedImage = cached
                loadedRequestKey = requestKey
                return
            }
            loadedImage = nil
            loadedRequestKey = nil
            let loaded = await AppIcons.imageAsync(for: app, miniature: miniature, pixels: pixels)
            guard !Task.isCancelled else { return }
            loadedImage = loaded
            loadedRequestKey = requestKey
        }
    }
}

struct FolderThumbnail: View {
    static let capacity = 9

    let apps: [InstalledApp]
    let size: CGFloat
    let accent: Color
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
            .animation(
                reduceMotion ? nil : .snappy(duration: 0.28, extraBounce: 0.10),
                value: apps.map(\.id)
            )
    }
}
