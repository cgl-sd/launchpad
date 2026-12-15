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

    var body: some View {
        if let icon = AppIcons.image(for: app, miniature: miniature) {
            Image(decorative: icon, scale: 2)
                .resizable()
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let miniature = size * 0.222
        let spacing = size * 0.03165
        let shape = RoundedRectangle(cornerRadius: size * 0.23)
        let preview = apps.prefix(Self.capacity)
        DeckGlassSurface(radius: size * 0.23)
            .allowsHitTesting(false)
            .overlay { shape.strokeBorder(.white.opacity(0.12)) }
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
                                            AppIconView(app: preview[index], miniature: true)
                                                .id(preview[index].id)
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
                reduceMotion ? nil : .snappy(duration: 0.30, extraBounce: 0.12),
                value: apps.map(\.id)
            )
    }
}
