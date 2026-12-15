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

            Menu {
                Button("Settings…", systemImage: "gearshape") { store.showSettings?() }
                Divider()
                sortMenu
                displayMenu
                browsingMenu
                Divider()
                if !store.query.isEmpty {
                    Button("Clear search") {
                        store.query = ""
                        focused = true
                    }
                }
                Button("Quit Launchpad") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 26, height: 28)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Settings…")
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

    private var sortMenu: some View {
        Menu("Sort by", systemImage: "arrow.up.arrow.down") {
            Picker("Sort by", selection: $store.options.sort) {
                ForEach(DeckSort.allCases) { sort in Text(sort.title).tag(sort) }
            }
            .pickerStyle(.inline)
            if store.options.sort != .manual { Toggle("Reverse order", isOn: $store.options.reverseSort) }
        }
    }

    private var displayMenu: some View {
        Menu("Display mode", systemImage: "macwindow") {
            Picker("Display mode", selection: $store.options.display) {
                ForEach(DisplayMode.allCases) { mode in Text(mode.title).tag(mode) }
            }
            .pickerStyle(.inline)
        }
    }

    private var browsingMenu: some View {
        Menu("Browsing style", systemImage: "square.grid.2x2") {
            Picker("Browsing style", selection: $store.options.browsing) {
                ForEach(BrowsingMode.allCases) { mode in Text(mode.title).tag(mode) }
            }
            .pickerStyle(.inline)
        }
    }
}
