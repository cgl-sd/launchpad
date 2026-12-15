import SwiftUI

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

    var body: some View {
        let miniature = size * 0.216
        let spacing = size * 0.028
        let shape = RoundedRectangle(cornerRadius: size * 0.23)
        let preview = apps.prefix(Self.capacity)
        shape
            .fill(accent.opacity(0.13))
            .overlay { shape.strokeBorder(accent.opacity(0.32)) }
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
            .padding(size * 0.064)
    }
}
