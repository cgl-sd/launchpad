import AppKit
import Observation
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class ShortcutRecording {
    var active = false
    var error: String?
}

struct SettingsView: View {
    private enum SectionID: String, CaseIterable, Identifiable {
        case experience, apps, layout
        var id: Self { self }
        var title: LocalizedStringKey {
            switch self {
            case .experience: "Experience"
            case .apps: "Apps"
            case .layout: "Layout"
            }
        }
        var icon: String {
            switch self {
            case .experience: "slider.horizontal.3"
            case .apps: "square.grid.2x2"
            case .layout: "tray.full"
            }
        }
    }

    @Bindable var store: DeckStore
    let recording: ShortcutRecording
    let startRecording: () -> Void
    let resetShortcut: () -> Void
    @State private var section = SectionID.experience
    @State private var loginEnabled = false
    @State private var message: String?
    @State private var confirmingReset = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(SectionID.allCases) { item in
                    Button { section = item } label: {
                        Label(item.title, systemImage: item.icon)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(9)
                            .background(section == item ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(section == item ? .isSelected : [])
                }
                Spacer()
            }
            .padding(12)
            .frame(width: 142)
            .background(.bar)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text(section.title)
                    .font(.title2.weight(.semibold))
                    .padding(.horizontal, 20)
                    .padding(.top, 20)

                Form {
                    switch section {
                    case .experience: experience
                    case .apps: apps
                    case .layout: layout
                    }
                }
                .formStyle(.grouped)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 580, minHeight: 590)
        .onAppear { readLoginStatus() }
        .alert("AppDeck Settings", isPresented: Binding(
            get: { message != nil }, set: { if !$0 { message = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .confirmationDialog("Reset the icon layout?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset layout", role: .destructive) { store.resetLayout() }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var experience: some View {
        Group {
            Section("Activation") {
                Toggle("Open at login", isOn: Binding(
                    get: { loginEnabled },
                    set: { updateLoginItem($0) }
                ))
                LabeledContent("Global shortcut") {
                    Button { startRecording() } label: {
                        if recording.active {
                            Text("Press a shortcut…")
                        } else if let label = store.shortcutLabel {
                            Text(verbatim: label).monospaced()
                        } else {
                            Text("Record shortcut")
                        }
                    }
                    Button("Reset", action: resetShortcut)
                }
                if let error = recording.error { Text(error).foregroundStyle(.red) }
                Picker("Hot corner", selection: $store.options.corner) {
                    ForEach(HotCorner.allCases) { corner in Text(corner.title).tag(corner) }
                }
            }
            Section("Window") {
                Picker("Display mode", selection: $store.options.display) {
                    ForEach(DisplayMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                Picker("Display", selection: $store.options.displayScreen) {
                    ForEach(DeckScreen.allCases) { screen in Text(screen.title).tag(screen) }
                }
                Toggle("Close when clicking blank space", isOn: $store.options.clickOutsideToClose)
                Toggle("Remember last page", isOn: $store.options.rememberPage)
            }
        }
    }

    private var apps: some View {
        Group {
            Section("App sources") {
                Text("System and Applications folders are scanned automatically.")
                    .foregroundStyle(.secondary)
                ForEach(store.options.extraSources, id: \.self) { source in
                    HStack {
                        Text(source.path).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button {
                            store.removeSource(source)
                        } label: {
                            Image(systemName: "minus.circle").accessibilityLabel("Remove folder")
                        }
                    }
                }
                Button("Add folder…", action: selectSource)
            }
            Section("Hidden apps") {
                Toggle("Show hidden apps in search", isOn: $store.options.showHiddenInSearch)
                if store.hiddenApps.isEmpty {
                    Text("Use an app’s context menu to hide it.").foregroundStyle(.secondary)
                }
                ForEach(store.hiddenApps) { app in
                    LabeledContent(app.name) {
                        Button("Show") { store.setHidden(false, appID: app.id) }
                    }
                }
            }
        }
    }

    private var layout: some View {
        Group {
            Section("Grid") {
                Picker("Browsing style", selection: $store.options.browsing) {
                    ForEach(BrowsingMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                Picker("Grid density", selection: $store.options.density) {
                    ForEach(DeckDensity.allCases) { density in Text(density.title).tag(density) }
                }
                Slider(value: $store.options.iconScaleValue, in: 0.72...1.26, step: 0.02) {
                    Text("Icon size")
                }
                Picker("Sort by", selection: $store.options.sort) {
                    ForEach(DeckSort.allCases) { sort in Text(sort.title).tag(sort) }
                }
                if store.options.sort != .manual {
                    Toggle("Reverse order", isOn: $store.options.reverseSort)
                }
                Toggle("Show app names", isOn: $store.options.showNames)
                Toggle("Frosted backdrop", isOn: $store.options.frostedBackground)
                if store.options.frostedBackground {
                    Slider(value: $store.options.backgroundOpacity, in: 0.30...0.95) {
                        Text("Tint opacity")
                    }
                }
            }
            Section("Layout backup") {
                HStack {
                    Button("Import…") { transferLayout(importing: true) }
                    Button("Export…") { transferLayout(importing: false) }
                    Spacer()
                    Button("Reset layout…") { confirmingReset = true }
                }
            }
        }
    }

    private func selectSource() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        guard let window = NSApp.keyWindow else { return }
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url { store.addSource(url) }
        }
    }

    private func transferLayout(importing: Bool) {
        let panel: NSSavePanel = importing ? NSOpenPanel() : NSSavePanel()
        panel.allowedContentTypes = [.json]
        if !importing { panel.nameFieldStringValue = "AppDeck-Layout.json" }
        guard let window = NSApp.keyWindow else { return }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                if importing { try store.importLayout(from: url) } else { try store.exportLayout(to: url) }
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func readLoginStatus() {
        let status = SMAppService.mainApp.status
        loginEnabled = status == .enabled || status == .requiresApproval
    }

    private func updateLoginItem(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval {
                    message = String(localized: "Allow AppDeck in System Settings under Login Items.")
                }
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            message = error.localizedDescription
        }
        readLoginStatus()
    }
}
