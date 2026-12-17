import AppKit
import Foundation
import ServiceManagement

enum LoginItemState: Equatable {
    case off
    case on
    case pendingApproval
    case unavailable

    init(status: SMAppService.Status) {
        switch status {
        case .notRegistered, .notFound: self = .off
        case .enabled: self = .on
        case .requiresApproval: self = .pendingApproval
        @unknown default: self = .unavailable
        }
    }

    var isOn: Bool { self == .on }
    var needsApproval: Bool { self == .pendingApproval }
}

/// Wraps the login-item calls so every status maps consistently to UI state
/// and registration failures get actionable recovery messages.
@MainActor
enum LoginItemService {
    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var state: LoginItemState { LoginItemState(status: status) }

    static var isInstalledInApplications: Bool {
        isInstalledLocation(Bundle.main.bundleURL)
    }

    /// The login item records the exact bundle path. The settings UI uses this
    /// check to refuse a build directory, mounted image, or translocated copy;
    /// moving the app later would leave a stale registration that blocks the
    /// installed copy.
    static func isInstalledLocation(
        _ bundleURL: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        let target = bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            homeDirectory.appendingPathComponent("Applications", isDirectory: true)
        ]
        return roots.contains { root in
            let path = root.resolvingSymlinksInPath().standardizedFileURL.path
            return target.hasPrefix(path.hasSuffix("/") ? path : path + "/")
        }
    }

    static var isEnabled: Bool {
        status == .enabled
    }

    /// Registers the app at its current bundle path. `SMAppService` keeps one
    /// login item per bundle identifier; an older copy at another path blocks
    /// this call with "Operation not permitted" instead of moving the entry.
    @discardableResult
    static func setEnabled(_ enabled: Bool) throws -> SMAppService.Status {
        let service = SMAppService.mainApp
        let current = service.status
        if enabled {
            if current == .enabled || current == .requiresApproval { return current }
            do {
                try service.register()
            } catch {
                if service.status == .notFound {
                    throw LoginItemIssue.blockedByAnotherCopy
                }
                throw LoginItemIssue.registrationFailed(error.localizedDescription)
            }
            let updated = service.status
            if updated == .enabled || updated == .requiresApproval { return updated }
            throw LoginItemIssue.registrationFailed(String(localized: "The system did not accept the login item."))
        }

        if current == .notFound || current == .notRegistered { return current }
        do {
            try service.unregister()
        } catch {
            if service.status == .notFound || service.status == .notRegistered { return service.status }
            throw LoginItemIssue.unregistrationFailed(error.localizedDescription)
        }
        let updated = service.status
        if updated == .enabled || updated == .requiresApproval {
            throw LoginItemIssue.unregistrationFailed(String(localized: "The login item is still enabled."))
        }
        return updated
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

enum LoginItemIssue: LocalizedError, Equatable {
    case requiresApproval
    case blockedByAnotherCopy
    case registrationFailed(String)
    case unregistrationFailed(String)

    var errorDescription: String? {
        switch self {
        case .requiresApproval:
            "已登记开机自动启动，但还需要在系统设置中允许 Launchpad。请打开“系统设置 → 通用 → 登录项与扩展”，在“登录项”中允许 Launchpad。"
        case .blockedByAnotherCopy:
            "无法登记当前安装的 Launchpad。系统里可能还保留着另一份 Launchpad 的登录项（例如开发目录或下载目录中的旧副本），它阻止当前版本注册。请打开“登录项与扩展”，移除旧的 Launchpad 登录项后，再回来开启。"
        case .registrationFailed(let detail):
            "未能开启开机自动启动。\(detail)"
        case .unregistrationFailed(let detail):
            "未能关闭开机自动启动。\(detail)"
        }
    }

    var opensLoginSettings: Bool {
        switch self {
        case .requiresApproval, .blockedByAnotherCopy: true
        case .registrationFailed, .unregistrationFailed: false
        }
    }
}
