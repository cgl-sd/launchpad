import SwiftUI

struct DeckSearchBar: View {
    @Bindable var store: DeckStore
    @FocusState.Binding var focused: Bool

    var body: some View {
        HStack(spacing: 9) {
            Button { focused = true } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 18, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search apps")

            TextField("Search apps", text: $store.query)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($focused)
                .onSubmit { store.activateSelection() }
                .accessibilityIdentifier("deckSearchField")

            Button {
                DeckMoreMenuController.shared.show(store: store)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 13)
        .frame(width: 241, height: 40)
        .background {
            DeckGlassSurface(radius: 20)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .overlay { Capsule().strokeBorder(.white.opacity(focused ? 0.26 : 0.13)).allowsHitTesting(false) }
        .frame(maxWidth: .infinity)
    }
}
