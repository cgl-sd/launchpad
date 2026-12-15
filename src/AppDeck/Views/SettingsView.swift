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
        case experience, layout, apps, advanced, about
        var id: Self { self }
        var title: LocalizedStringKey {
            switch self {
            case .experience: "General"
            case .apps: "Apps"
            case .layout: "Appearance"
            case .advanced: "Advanced"
            case .about: "About"
            }
        }
        var icon: String {
            switch self {
            case .experience: "slider.horizontal.3"
            case .apps: "square.grid.2x2"
            case .layout: "tray.full"
            case .advanced: "switch.2"
            case .about: "info.circle"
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
                    case .advanced: advanced
                    case .about: about
                    }
                }
                .formStyle(.grouped)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 580, minHeight: 590)
        .onAppear { readLoginStatus() }
        .alert("Launchpad Settings", isPresented: Binding(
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
            Section("Window") {
                Picker("Display mode", selection: $store.options.display) {
                    ForEach(DisplayMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                Toggle("Hide Dock in full screen", isOn: $store.options.hideDock)
            }
            Section("Grid") {
                Picker("Browsing style", selection: $store.options.browsing) {
                    ForEach(BrowsingMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                Picker("Grid density", selection: $store.options.density) {
                    ForEach(DeckDensity.allCases) { density in Text(density.title).tag(density) }
                }
                Picker("Columns", selection: $store.options.columnOverride) {
                    Text("Automatic").tag(0)
                    ForEach(4...9, id: \.self) { Text($0.formatted()).tag($0) }
                }
                Picker("Rows", selection: $store.options.rowOverride) {
                    Text("Automatic").tag(0)
                    ForEach(2...5, id: \.self) { Text($0.formatted()).tag($0) }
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
            }
            Section("Background") {
                Toggle("Frosted backdrop", isOn: $store.options.frostedBackground)
                if !store.options.frostedBackground {
                    Toggle("Use desktop wallpaper", isOn: $store.options.useDesktopWallpaper)
                }
                if store.options.frostedBackground {
                    Slider(value: $store.options.backgroundOpacity, in: 0.30...0.95) {
                        Text("Tint opacity")
                    }
                } else if store.options.useDesktopWallpaper {
                    Slider(value: $store.options.wallpaperDimming, in: 0.05...0.7) {
                        Text("Wallpaper dimming")
                    }
                }
            }
        }
    }

    private var advanced: some View {
        Group {
            Section("Window behavior") {
                Picker("Display", selection: $store.options.displayScreen) {
                    ForEach(DeckScreen.allCases) { screen in Text(screen.title).tag(screen) }
                }
                Toggle("Close when clicking blank space", isOn: $store.options.clickOutsideToClose)
                Toggle("Remember last page", isOn: $store.options.rememberPage)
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

    private var about: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .scaledToFit()
                .frame(width: 86, height: 86)
                .accessibilityHidden(true)
            Text("Launchpad").font(.title.bold())
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text("Version \(version)").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(22)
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
        if !importing { panel.nameFieldStringValue = "Launchpad-Layout.json" }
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
                    message = String(localized: "Allow Launchpad in System Settings under Login Items.")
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
