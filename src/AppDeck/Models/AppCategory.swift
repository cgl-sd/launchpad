import Foundation

enum AppCategory: String, Codable, CaseIterable {
    case office, communication, assistant, development, study, browser, network
    case files, media, creative, lifestyle, games, utilities, system, other

    var title: String {
        switch self {
        case .office: "办公效率"
        case .communication: "社交通讯"
        case .assistant: "AI 助手"
        case .development: "开发工具"
        case .study: "学习科研"
        case .browser: "浏览器"
        case .network: "网络与远程"
        case .files: "文件管理"
        case .media: "影音娱乐"
        case .creative: "设计创作"
        case .lifestyle: "生活服务"
        case .games: "游戏"
        case .utilities: "实用工具"
        case .system: "系统工具"
        case .other: "其他"
        }
    }

    // Prefer known identities for apps with missing or misleading store categories.
    static func classify(bundleID: String?, filename: String, declared: String?) -> Self? {
        let id = bundleID?.lowercased() ?? ""
        switch id {
        case "com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome",
             "com.microsoft.edgemac", "org.mozilla.firefox", "com.brave.browser",
             "com.operasoftware.opera", "company.thebrowser.browser", "com.vivaldi.vivaldi":
            return .browser
        case "com.apple.mail", "com.apple.addressbook", "com.apple.mobilephone", "com.apple.facetime",
             "com.tencent.qq", "com.tencent.xinwechat", "com.tencent.weworkmac", "com.tencent.meeting",
             "us.zoom.xos", "com.microsoft.teams2", "com.tinyspeck.slackmacgap", "com.hnc.discord":
            return .communication
        case "com.openai.chat", "com.openai.codex", "com.anthropic.claudefordesktop",
             "com.google.geminimacos", "com.bot.pc.doubao", "com.tencent.workbuddy.mac",
             "com.deepseek.dsh", "com.apple.siri.launcher", "com.apple.campo":
            return .assistant
        case "com.apple.terminal", "com.apple.scripteditor2", "com.googlecode.iterm2",
             "com.microsoft.vscode", "com.apple.dt.xcode", "dev.codexusage.codexusage":
            return .development
        case "org.zotero.zotero", "com.mathworks.matlab", "com.oleafly.app", "texshop",
             "com.googlecode.mactlmgr.tlu", "fr.chachatelier.pierre.latexit",
             "edu.ucsd.cs.mmccrack.bibdesk", "edu.hm.cs.hint.hintview":
            return .study
        case "com.apple.screensharing", "com.apple.screencontinuity", "com.apple.airport.airportutility",
             "com.apple.wifi.diagnostics", "com.microsoft.rdc.macos", "com.netease.uuremote",
             "io.github.clash-verge-rev.clash-verge-rev", "com.tailscale.ipn.macos":
            return .network
        case "com.baidu.baidunetdisk-mac", "com.quark.clouddrive.desktop", "com.getdropbox.dropbox",
             "com.microsoft.onedrive", "com.google.drivefs", "com.jinghaoshe.ezip",
             "com.apple.archiveutility", "com.apple.bluetoothfileexchange", "com.apple.folderactionssetup":
            return .files
        case "com.bytedance.douyin.desktop", "com.apple.podcasts", "com.apple.dvdplayer",
             "com.apple.quicktimeplayerx", "com.colliderli.iina", "org.videolan.vlc":
            return .media
        case "com.lemon.lvpro", "com.obsproject.obs-studio", "com.apple.finalcut", "com.apple.imovieapp",
             "com.apple.colorsyncutility", "com.apple.digitalcolormeter", "com.apple.generativeplaygroundapp",
             "com.apple.voicememos", "com.apple.photobooth", "com.apple.image_capture",
             "com.apple.screenshot.launcher", "com.apple.deskcam", "com.snipaste", "com.figma.desktop":
            return .creative
        case "com.apple.findmy", "com.apple.stocks", "com.apple.home", "com.apple.clock", "com.apple.weather":
            return .lifestyle
        case "com.apple.journal", "com.weekflow.app": return .office
        case "com.apple.diskutility", "com.apple.appleseed.feedbackassistant", "com.apple.magnifier",
             "com.apple.aboutthismaclauncher", "com.apple.expansionslotutility", "com.apple.directoryutility",
             "com.apple.ticket-viewer", "com.apple.systempreferences", "com.apple.activitymonitor",
             "com.apple.systemprofiler", "com.apple.keychainaccess", "com.apple.passwords",
             "com.apple.migrateassistant", "com.apple.backup.launcher", "com.apple.console",
             "com.apple.voiceoverutility", "com.apple.printcenter", "com.apple.appstore":
            return .system
        case "org.s2arm.macos.nx2apple": return .games
        case "com.apple.calculator", "app.remixdesign.launchos", "com.nuebling.mac-mouse-fix": return .utilities
        default: break
        }

        // Some distributions use generic bundle identifiers (for example Electron).
        switch filename.lowercased() {
        case "finalshell", "anydesk", "teamviewer": return .network
        case "wechatwebdevtools", "微信开发者工具": return .development
        case "steam", "epic games launcher": return .games
        default: break
        }

        let prefix = "public.app-category."
        guard let declared, declared.hasPrefix(prefix) else { return nil }
        let kind = declared.dropFirst(prefix.count)
        if kind == "games" || kind.hasSuffix("-games") { return .games }
        switch kind {
        case "productivity", "business": return .office
        case "social-networking": return .communication
        case "developer-tools": return .development
        case "education", "reference", "books": return .study
        case "entertainment", "music", "video": return .media
        case "graphics-design", "photography": return .creative
        case "finance", "healthcare-fitness", "lifestyle", "medical", "news",
             "sports", "travel", "weather", "food-drink", "navigation", "shopping": return .lifestyle
        case "utilities": return .utilities
        default: return nil
        }
    }
}
