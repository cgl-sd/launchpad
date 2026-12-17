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

@MainActor @Observable
final class SettingsNavigation {
    var section: SettingsSection = .general
    let updates = UpdateChecker()
    var presentationCount = 0
}

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, appearance, apps, advanced, about

    var id: Self { self }

    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .appearance: String(localized: "Interface")
        case .apps: String(localized: "Apps")
        case .advanced: String(localized: "Advanced")
        case .about: String(localized: "About")
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "circle.hexagongrid"
        case .apps: "square.grid.2x2"
        case .advanced: "slider.horizontal.3"
        case .about: "info.circle"
        }
    }
}

struct SettingsView: View {
    static let windowSize = CGSize(width: 400, height: 532)

    @Bindable var store: DeckStore
    @Bindable var navigation: SettingsNavigation
    let recording: ShortcutRecording
    let startRecording: () -> Void
    let resetShortcut: () -> Void
    let close: () -> Void

    @State private var loginState: LoginItemState = .off
    @State private var loginLocationAllowed = LoginItemService.isInstalledInApplications
    @State private var messageTitle = "Launchpad 设置"
    @State private var message: String?
    @State private var opensLoginSettings = false
    @State private var confirmingReset = false
    @State private var isImportingLayout = false
    @State private var pendingImportURL: URL?
    @State private var confirmingImport = false

    private let accent = Color(red: 0.0, green: 0.48, blue: 1.0)
    private let card = Color(red: 0.957, green: 0.957, blue: 0.968)
    private let primaryInk = Color(red: 0.10, green: 0.10, blue: 0.12)
    private let secondaryInk = Color(red: 0.48, green: 0.48, blue: 0.52)

    private var pagePadding: CGFloat {
        switch navigation.section {
        case .about: 0
        case .advanced: 10
        default: 18
        }
    }

    private var automaticRows: Int {
        max(1, store.homeCapacity / max(1, store.homeColumns))
    }

    private var preferences: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Color.black.opacity(0.10)).frame(height: 1)
            ScrollView(.vertical, showsIndicators: false) {
                Group {
                    switch navigation.section {
                    case .general: generalPage
                    case .appearance: appearancePage
                    case .apps: appsPage
                    case .advanced: advancedPage
                    case .about: aboutPage.containerRelativeFrame(.vertical)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, pagePadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(navigation.section)
            Rectangle().fill(Color.black.opacity(0.10)).frame(height: 1)
            footer
        }
    }

    var body: some View {
        preferences
        .frame(width: Self.windowSize.width, height: Self.windowSize.height)
        .background(Color(red: 0.992, green: 0.992, blue: 0.994))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.black.opacity(0.12))
        }
        .overlay(alignment: .topLeading) {
            Button(action: close) {
                Circle()
                    .fill(Color(red: 1.0, green: 0.37, blue: 0.35))
                    .frame(width: 14, height: 14)
                    .overlay {
                        Image(systemName: "xmark")
                            .font(.system(size: 6, weight: .bold))
                            .foregroundStyle(.black.opacity(0.45))
                    }
            }
            .buttonStyle(.plain)
            .padding(.leading, 8)
            .padding(.top, 8)
            .accessibilityLabel(Text("Close"))
        }
        .environment(\.colorScheme, .light)
        .preferredColorScheme(.light)
        .foregroundStyle(primaryInk)
        .task(id: navigation.presentationCount) { readLoginStatus() }
        .alert(messageTitle, isPresented: Binding(
            get: { message != nil },
            set: {
                if !$0 {
                    message = nil
                    opensLoginSettings = false
                }
            }
        )) {
            if opensLoginSettings {
                Button("打开登录项设置") {
                    opensLoginSettings = false
                    LoginItemService.openSystemSettings()
                }
            }
            Button("好", role: .cancel) { opensLoginSettings = false }
        } message: {
            Text(message ?? "")
        }
        .confirmationDialog("要重置图标排列吗？", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("重置排列", role: .destructive) { store.resetLayout() }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("导入布局备份？", isPresented: $confirmingImport, titleVisibility: .visible) {
            Button("导入", role: .destructive) {
                if let url = pendingImportURL { startImport(from: url) }
                pendingImportURL = nil
            }
            Button("取消", role: .cancel) { pendingImportURL = nil }
        } message: {
            Text("当前排列、隐藏状态和排序方式会被此备份替换，已有撤销记录会失效。")
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            ForEach(SettingsSection.allCases) { item in
                Button { navigation.section = item } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.icon)
                            .font(.system(size: 19, weight: .regular))
                            .frame(height: 22)
                        Text(item.title)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(navigation.section == item ? accent : secondaryInk)
                    .frame(width: 64, height: 50)
                    .background {
                        if navigation.section == item {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(card)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(navigation.section == item ? .isSelected : [])
            }
        }
        .padding(.horizontal, 28)
        .frame(height: 68)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text(navigation.section == .about ? "© 2026 Launchpad" : "Launchpad \(navigation.updates.installedVersion)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(secondaryInk)
            Spacer()
            Button("完成", action: close)
                .buttonStyle(SettingsPillButtonStyle(prominent: true, accent: accent))
        }
        .padding(.horizontal, 16)
        .frame(height: 42)
    }

    private var generalPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsBlock(title: "启动") {
                SettingsRow {
                    Text("开机自动启动")
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { loginState.isOn },
                        set: { updateLoginItem($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(accent)
                    .controlSize(.regular)
                    .disabled(!loginLocationAllowed)
                    .accessibilityLabel(Text("开机自动启动"))
                }
            }
            if !loginLocationAllowed {
                HStack(spacing: 10) {
                    Image(systemName: "folder.badge.questionmark")
                        .foregroundStyle(Color(red: 0.76, green: 0.40, blue: 0.02))
                    Text("请先将 Launchpad 移入“应用程序”文件夹，再开启开机自动启动。")
                        .foregroundStyle(secondaryInk)
                }
                .font(.system(size: 11.5, weight: .medium))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if loginState.needsApproval {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color(red: 0.76, green: 0.40, blue: 0.02))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("等待系统允许")
                        Text("在“系统设置 → 通用 → 登录项与扩展”中允许 Launchpad 后才会生效。")
                            .foregroundStyle(secondaryInk)
                    }
                    Spacer()
                    Button("打开登录项设置") {
                        LoginItemService.openSystemSettings()
                    }
                    .buttonStyle(SettingsPillButtonStyle(prominent: true, accent: accent))
                }
                .font(.system(size: 11.5, weight: .medium))
                .padding(10)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            SettingsBlock(title: "快捷键") {
                SettingsRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("全局快捷键")
                        if let error = recording.error {
                            Text(error).font(.system(size: 10)).foregroundStyle(.red)
                        }
                    }
                    Spacer()
                    Button(action: startRecording) {
                        Text(recording.active ? "请按下快捷键…" : (store.shortcutLabel ?? "录制快捷键"))
                            .monospacedDigit()
                            .frame(minWidth: 92)
                    }
                    .buttonStyle(SettingsPillButtonStyle(prominent: false, accent: accent))
                    if store.options.shortcut != nil && !recording.active {
                        Button("重置", action: resetShortcut)
                            .buttonStyle(.plain)
                            .font(.system(size: 11))
                            .foregroundStyle(secondaryInk)
                    }
                }
                SettingsDivider()
                SettingsRow {
                    Text("触发角")
                    Spacer()
                    Picker("触发角", selection: $store.options.corner) {
                        ForEach(HotCorner.allCases) { corner in Text(corner.title).tag(corner) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 112)
                }
                SettingsDivider()
                SettingsRow {
                    Text("系统键盘快捷键")
                    Spacer()
                    Button("打开系统设置") { openKeyboardSettings() }
                        .buttonStyle(SettingsPillButtonStyle(prominent: false, accent: accent))
                }
            }

            SettingsBlock(title: "窗口行为") {
                SettingsRow {
                    Text("点击空白处收起")
                    Spacer()
                    Toggle("", isOn: $store.options.clickOutsideToClose)
                        .labelsHidden().toggleStyle(.switch).tint(accent)
                        .accessibilityLabel(Text("点击空白处收起"))
                }
                SettingsDivider()
                SettingsRow {
                    Text("收起后保留当前页")
                    Spacer()
                    Toggle("", isOn: $store.options.rememberPage)
                        .labelsHidden().toggleStyle(.switch).tint(accent)
                        .accessibilityLabel(Text("收起后保留当前页"))
                }
            }
        }
    }

    private var appearancePage: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsBlock(title: "显示模式") {
                HStack(spacing: 16) {
                    Text("显示模式")
                    Spacer(minLength: 6)
                    DisplayModeChoice(mode: .withDock, selected: store.options.dockDisplayMode, accent: accent) {
                        store.options.dockDisplayMode = .withDock
                    }
                    DisplayModeChoice(mode: .withoutDock, selected: store.options.dockDisplayMode, accent: accent) {
                        store.options.dockDisplayMode = .withoutDock
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 86)
            }

            SettingsBlock(title: "布局") {
                SettingsRow {
                    Text("排序方式")
                    Spacer()
                    Picker("排序方式", selection: $store.options.sort) {
                        ForEach(DeckSort.allCases) { sort in Text(sort.title).tag(sort) }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 132)
                }
                SettingsDivider()
                SettingsRow {
                    Text("图标大小")
                    Spacer()
                    Picker("图标大小", selection: $store.options.density) {
                        ForEach(DeckDensity.allCases) { density in Text(density.title).tag(density) }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 132)
                    .accessibilityLabel(Text("图标大小"))
                }
                SettingsDivider()
                SettingsRow {
                    Text("浏览样式")
                    Spacer()
                    HStack(spacing: 12) {
                        ForEach(BrowsingMode.allCases) { mode in
                            Button { store.options.browsing = mode } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: store.options.browsing == mode ? "largecircle.fill.circle" : "circle")
                                        .foregroundStyle(store.options.browsing == mode ? accent : Color.gray.opacity(0.45))
                                    Text(mode.title)
                                }
                                .font(.system(size: 13))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                SettingsDivider()
                SettingsRow {
                    Text("网格布局")
                    Spacer()
                    Stepper(value: Binding(
                        get: { store.options.preferredColumns ?? store.homeColumns },
                        set: { store.options.preferredColumns = $0 }
                    ), in: 1...9) {
                        Text("\(store.options.preferredColumns ?? store.homeColumns) 列")
                            .monospacedDigit()
                            .frame(width: 32)
                    }
                    .controlSize(.small)
                    Stepper(value: Binding(
                        get: { store.options.preferredRows ?? automaticRows },
                        set: { store.options.rowOverride = $0 }
                    ), in: 1...5) {
                        Text("\(store.options.preferredRows ?? automaticRows) 行")
                            .monospacedDigit()
                            .frame(width: 32)
                    }
                    .controlSize(.small)
                }
                SettingsDivider()
                SettingsRow {
                    Text("网格大小")
                    Spacer()
                    Button("恢复自动") {
                        store.options.preferredColumns = nil
                        store.options.preferredRows = nil
                    }
                    .buttonStyle(SettingsPillButtonStyle(prominent: false, accent: accent))
                    .disabled(store.options.preferredColumns == nil && store.options.preferredRows == nil)
                }
                SettingsDivider()
                SettingsRow {
                    Text("自动补位")
                    Spacer()
                    Toggle("自动补位", isOn: $store.options.autoFill)
                        .labelsHidden().toggleStyle(.switch).tint(accent)
                        .accessibilityLabel(Text("自动补位"))
                }
                SettingsDivider()
                SettingsRow {
                    Text("自动整理")
                    Spacer()
                    HStack(spacing: 8) {
                        if store.canUndoOrganization {
                            Button("撤销") { store.undoOrganization() }
                                .buttonStyle(SettingsPillButtonStyle(prominent: false, accent: accent))
                        }
                        Button("立即整理") { store.organize() }
                            .buttonStyle(SettingsPillButtonStyle(prominent: false, accent: accent))
                    }
                }
            }

            VStack(spacing: 0) {
                SettingsRow {
                    Text("隐藏应用名称")
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { !store.options.showNames },
                        set: { store.options.showNames = !$0 }
                    ))
                    .labelsHidden().toggleStyle(.switch).tint(accent)
                    .accessibilityLabel(Text("隐藏应用名称"))
                }
            }
            .background(card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            SettingsBlock(title: "背景") {
                SettingsRow {
                    Text("类型")
                    Spacer()
                    HStack(spacing: 12) {
                        backgroundChoice("系统壁纸", selected: !store.options.frostedBackground) {
                            store.options.useDesktopWallpaper = true
                            store.options.frostedBackground = false
                        }
                        backgroundChoice("毛玻璃", selected: store.options.frostedBackground) {
                            store.options.frostedBackground = true
                        }
                    }
                }
                SettingsDivider()
                if store.options.frostedBackground {
                    SettingsRow {
                        Text("背景不透明度")
                        Spacer()
                        Slider(value: $store.options.backgroundOpacity, in: 0.30...0.95)
                            .frame(width: 126)
                    }
                } else {
                    SettingsRow {
                        Text("壁纸不透明度")
                        Spacer()
                        Slider(value: $store.options.wallpaperOpacity, in: 0...1)
                            .frame(width: 126)
                    }
                }
            }
        }
    }

    private var appsPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !store.unavailableSources.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text("部分应用来源无法读取，已保留上次的应用列表。")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(red: 0.76, green: 0.40, blue: 0.02))
                    ForEach(store.unavailableSources, id: \.self) { source in
                        Text(source.path)
                            .font(.system(size: 10))
                            .foregroundStyle(secondaryInk)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            SettingsBlock(title: "应用来源") {
                ForEach(store.options.extraSources, id: \.self) { source in
                    HStack(spacing: 10) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(Color(red: 0.24, green: 0.67, blue: 0.94))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(source.lastPathComponent)
                            Text(source.path).font(.system(size: 10)).foregroundStyle(secondaryInk).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Button {
                            store.removeSource(source)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(secondaryInk)
                        }
                        .buttonStyle(.plain)
                        .help("移除应用来源")
                        .accessibilityLabel(Text("移除应用来源：\(source.lastPathComponent)"))
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 48)
                    SettingsDivider()
                }
                HStack(spacing: 10) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Color(red: 0.24, green: 0.67, blue: 0.94))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("应用程序")
                        Text("默认路径").font(.system(size: 10.5)).foregroundStyle(secondaryInk)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 48)
                SettingsDivider()
                HStack(spacing: 12) {
                    Button(action: selectSource) {
                        Image(systemName: "plus").frame(width: 32, height: 28)
                    }
                    .buttonStyle(.plain)
                    .help("添加应用来源")
                    .accessibilityLabel(Text("添加应用来源"))
                    Spacer()
                }
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(Color.black.opacity(0.025))
            }

            SettingsBlock(title: "隐藏的应用") {
                SettingsRow {
                    Text("在搜索结果中显示隐藏应用")
                    Spacer()
                    Toggle("", isOn: $store.options.showHiddenInSearch)
                        .labelsHidden().toggleStyle(.switch).tint(accent)
                        .accessibilityLabel(Text("在搜索结果中显示隐藏应用"))
                }
            }

            if store.hiddenApps.isEmpty {
                VStack(spacing: 8) {
                    Text("暂无隐藏应用").font(.system(size: 15, weight: .semibold))
                    Text("右键点击应用即可选择隐藏").font(.system(size: 12)).foregroundStyle(secondaryInk)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 124)
                .background(card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    ForEach(store.hiddenApps) { app in
                        SettingsRow {
                            AppIconView(app: app, displaySize: 26).frame(width: 26, height: 26)
                            Text(app.name).lineLimit(1)
                            Spacer()
                            Button("显示") { store.setHidden(false, appID: app.id) }
                                .buttonStyle(SettingsPillButtonStyle(prominent: false, accent: accent))
                        }
                        if app.id != store.hiddenApps.last?.id { SettingsDivider() }
                    }
                }
                .background(card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private var advancedPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsBlock(title: "窗口显示") {
                SettingsRow {
                    Text("显示屏幕")
                    Spacer()
                    Picker("显示屏幕", selection: $store.options.displayScreen) {
                        ForEach(DeckScreen.allCases) { screen in Text(screen.title).tag(screen) }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 140)
                }
            }

            SettingsBlock(title: "应用与数据") {
                SettingsRow {
                    Text("重新扫描应用")
                    Spacer()
                    Button(store.isScanning ? "扫描中…" : "立即扫描") { store.refresh(force: true) }
                        .buttonStyle(SettingsPillButtonStyle(prominent: false, accent: accent))
                        .disabled(store.isScanning)
                }
                SettingsDivider()
                SettingsRow {
                    Text("布局备份")
                    Spacer()
                    HStack(spacing: 8) {
                        Button(isImportingLayout ? "导入中…" : "导入…") { transferLayout(importing: true) }
                        Button("导出…") { transferLayout(importing: false) }
                    }
                    .buttonStyle(SettingsPillButtonStyle(prominent: false, accent: accent))
                    .disabled(isImportingLayout)
                }
                SettingsDivider()
                SettingsRow {
                    Text("重置布局")
                    Spacer()
                    Button("重置…") { confirmingReset = true }
                        .buttonStyle(SettingsPillButtonStyle(prominent: false, accent: accent))
                        .disabled(isImportingLayout)
                }
            }

            SettingsBlock(title: "快捷键") {
                SettingsRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("全局快捷键")
                        if let error = recording.error {
                            Text(error).font(.system(size: 10)).foregroundStyle(.red)
                        }
                    }
                    Spacer()
                    Button {
                        startRecording()
                    } label: {
                        Text(recording.active ? "请按下快捷键…" : (store.shortcutLabel ?? "录制快捷键"))
                            .monospacedDigit()
                    }
                    .buttonStyle(SettingsPillButtonStyle(prominent: false, accent: accent))
                    if store.options.shortcut != nil && !recording.active {
                        Button("重置", action: resetShortcut)
                            .buttonStyle(.plain)
                            .font(.system(size: 11))
                            .foregroundStyle(secondaryInk)
                    }
                }
            }
        }
    }

    private var aboutPage: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .scaledToFit()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)

            Text("Launchpad")
                .font(.system(size: 27, weight: .bold))
                .padding(.top, 8)

            Text("原汁原味的 macOS 启动台")
                .font(.system(size: 13))
                .foregroundStyle(secondaryInk)
                .padding(.top, 6)

            updateControls
                .padding(.top, 22)
        }
        .frame(maxWidth: .infinity)
    }

    private var updateControls: some View {
        let updates = navigation.updates
        return VStack(spacing: 12) {
            HStack(spacing: 6) {
                Text(updates.installedVersion)
                switch updates.status {
                case .current: Text("· 已是最新版")
                case .available(let tag): Text("· 发现新版本 \(tag)")
                case .failed(let reason): Text("· \(reason)")
                case .idle, .checking: EmptyView()
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(secondaryInk)
            .accessibilityElement(children: .combine)

            if case .available = updates.status {
                Link("前往 GitHub 下载", destination: UpdateChecker.releasesPage)
                    .buttonStyle(SettingsPillButtonStyle(prominent: true, accent: accent))
            } else {
                HStack(spacing: 10) {
                    Button(updates.status == .checking ? "正在检查…" : "检查更新") { updates.check() }
                        .buttonStyle(SettingsPillButtonStyle(prominent: false, accent: accent))
                        .disabled(updates.status == .checking)
                    if case .failed = updates.status {
                        Link("查看发布页", destination: UpdateChecker.releasesPage)
                            .foregroundStyle(accent)
                    }
                }
            }
        }
    }

    private func backgroundChoice(_ title: LocalizedStringKey, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? accent : Color.gray.opacity(0.45))
                Text(title)
            }
            .font(.system(size: 13))
        }
        .buttonStyle(.plain)
    }

    private func selectSource() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard let window = NSApp.keyWindow ?? NSApp.windows.first else { return }
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url { store.addSource(url) }
        }
    }

    private func transferLayout(importing: Bool) {
        guard !isImportingLayout else { return }
        let panel: NSSavePanel = importing ? NSOpenPanel() : NSSavePanel()
        panel.allowedContentTypes = [.json]
        if !importing { panel.nameFieldStringValue = "Launchpad-Layout.json" }
        guard let window = NSApp.keyWindow ?? NSApp.windows.first else { return }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            if importing {
                pendingImportURL = url
                confirmingImport = true
            } else {
                do { try store.exportLayout(to: url) }
                catch { showMessage(error.localizedDescription) }
            }
        }
    }

    private func startImport(from url: URL) {
        guard !isImportingLayout else { return }
        isImportingLayout = true
        Task { @MainActor in
            defer { isImportingLayout = false }
            do { try await store.importLayout(from: url) }
            catch { showMessage(error.localizedDescription) }
        }
    }

    private func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func readLoginStatus() {
        loginLocationAllowed = LoginItemService.isInstalledInApplications
        guard loginLocationAllowed else {
            loginState = .off
            return
        }
        let registration = LoginItemService.refreshRegistration()
        loginState = registration.state
        if let issue = registration.issue {
            showMessage(issue.localizedDescription, title: "开机自动启动", opensLoginSettings: issue.opensLoginSettings)
        }
    }

    private func updateLoginItem(_ enabled: Bool) {
        guard loginLocationAllowed else {
            loginState = .off
            showMessage("请先将 Launchpad 移入“应用程序”文件夹，再开启开机自动启动。", title: "开机自动启动")
            return
        }
        do {
            let status = try LoginItemService.setEnabled(enabled)
            loginState = LoginItemState(status: status)
            if loginState.needsApproval {
                let issue = LoginItemIssue.requiresApproval
                showMessage(issue.localizedDescription, title: "开机自动启动", opensLoginSettings: true)
            }
        } catch let issue as LoginItemIssue {
            loginState = LoginItemService.refreshRegistration().state
            showMessage(issue.localizedDescription, title: "开机自动启动", opensLoginSettings: issue.opensLoginSettings)
        } catch {
            loginState = LoginItemService.refreshRegistration().state
            showMessage(error.localizedDescription, title: "开机自动启动")
        }
    }

    private func showMessage(_ text: String, title: String = "Launchpad 设置", opensLoginSettings: Bool = false) {
        messageTitle = title
        self.opensLoginSettings = opensLoginSettings
        message = text
    }
}

private struct SettingsBlock<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    private let card = Color(red: 0.957, green: 0.957, blue: 0.968)

    init(title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(red: 0.12, green: 0.12, blue: 0.14))
                .padding(.leading, 10)
            VStack(spacing: 0) {
                content
            }
            .background(card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

private struct SettingsRow<Content: View>: View {
    @ViewBuilder let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 10) {
            content
        }
        .font(.system(size: 13.5, weight: .medium))
        .padding(.horizontal, 12)
        .frame(minHeight: 42)
    }
}

private struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.black.opacity(0.085))
            .frame(height: 1)
            .padding(.horizontal, 12)
    }
}

private struct SettingsPillButtonStyle: ButtonStyle {
    let prominent: Bool
    let accent: Color
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(prominent ? Color.white : Color(red: 0.18, green: 0.18, blue: 0.20))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(
                prominent
                    ? accent.opacity(enabled ? 1 : 0.45)
                    : Color(red: 0.89, green: 0.89, blue: 0.915).opacity(enabled ? 1 : 0.55),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}

private struct DisplayModeChoice: View {
    let mode: DisplayMode
    let selected: DisplayMode
    let accent: Color
    let action: () -> Void

    var body: some View {
        let isSelected = selected == mode
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.10, green: 0.34, blue: 0.72), Color(red: 0.24, green: 0.58, blue: 0.92)],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            )
                        )
                    VStack(spacing: 4) {
                        ForEach(0..<2) { _ in
                            HStack(spacing: 4) {
                                ForEach(0..<6) { _ in
                                    RoundedRectangle(cornerRadius: 1.5)
                                        .fill(Color.white.opacity(0.76))
                                        .frame(width: 6, height: 5)
                                }
                            }
                        }
                        if mode == .withDock {
                            Spacer(minLength: 3)
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color.white.opacity(0.45))
                                .overlay {
                                    HStack(spacing: 2.5) {
                                        ForEach(0..<5) { _ in
                                            RoundedRectangle(cornerRadius: 1)
                                                .fill(Color.white.opacity(0.85))
                                                .frame(width: 4, height: 4)
                                        }
                                    }
                                }
                                .frame(width: 46, height: 7)
                        }
                    }
                    .padding(.vertical, mode == .withDock ? 5 : 0)
                }
                .frame(width: 74, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isSelected ? accent : Color.black.opacity(0.18), lineWidth: isSelected ? 2.5 : 1)
                }
                .padding(2)
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(accent.opacity(0.25), lineWidth: 2)
                    }
                }
                Text(mode.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(red: 0.16, green: 0.16, blue: 0.18))
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
