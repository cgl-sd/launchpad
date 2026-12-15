import SwiftUI

struct DeckFolderAnchors: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newer in newer })
    }
}

struct DeckFolderMotion: ViewModifier {
    let scale: CGFloat
    let offset: CGSize
    let opacity: Double

    func body(content: Content) -> some View {
        content.scaleEffect(scale).offset(offset).opacity(opacity)
    }
}

struct DeckFolderView: View {
    let folder: AppFolder
    let store: DeckStore
    let accent: Color

    var body: some View {
        GeometryReader { geometry in
            let metrics = DeckGridMetrics(
                size: CGSize(width: geometry.size.width - 42, height: geometry.size.height - 112),
                iconSize: min(86, store.options.density.iconSize * store.options.iconScaleValue),
                columnWidth: 112,
                folder: true
            )
            VStack(spacing: 0) {
                HStack {
                    FolderNameField(folder: folder, store: store)
                        .font(.system(size: 22, weight: .semibold))
                    Spacer()
                    Button {
                        store.openFolderID = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 32, height: 32)
                            .background(.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close folder")
                }
                .frame(height: 60)

                DeckGrid(store: store, metrics: metrics, accent: accent, folder: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                DeckPagination(store: store)
                    .frame(height: 42)
            }
            .padding(.horizontal, 21)
            .padding(.bottom, 10)
        }
        .background(
            Color(red: 0.09, green: 0.15, blue: 0.22),
            in: RoundedRectangle(cornerRadius: 27)
        )
        .overlay { RoundedRectangle(cornerRadius: 27).strokeBorder(accent.opacity(0.24)) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(folder.name)
    }
}

private struct FolderNameField: View {
    let folder: AppFolder
    let store: DeckStore
    @State private var editing = false
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        if editing {
            TextField("Folder name", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 280)
                .focused($focused)
                .onAppear {
                    focused = true
                    store.isRenamingFolder = true
                }
                .onDisappear { store.isRenamingFolder = false }
                .onExitCommand { editing = false }
                .onSubmit(commit)
                .onChange(of: focused) { _, value in
                    if !value { commit() }
                }
        } else {
            Button {
                name = folder.name
                editing = true
            } label: {
                HStack(spacing: 9) {
                    Text(folder.name).lineLimit(1)
                    Image(systemName: "pencil")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .buttonStyle(.plain)
            .help("Rename folder")
        }
    }

    private func commit() {
        guard editing else { return }
        store.renameFolder(folder.id, to: name)
        editing = false
    }
}
