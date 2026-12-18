import AppKit
import CryptoKit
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
    private static let pathKey = "AppDeck.loginItem.path.v1"
    private static let fingerprintKey = "AppDeck.loginItem.fingerprint.v1"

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

    private static let currentPath: String = {
        Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
    }()

    /// A signature-independent fingerprint lets ad-hoc rebuilds at the same
    /// path (and copies moved to a new path) be recognized as a newer identity.
    private static let currentFingerprint: String = {
        var hasher = SHA256()
        if let executable = Bundle.main.executableURL, let data = try? Data(contentsOf: executable) {
            hasher.update(data: data)
        }
        let info = Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist")
        if let data = try? Data(contentsOf: info) {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }()

    private static var storedRegistration: (path: String?, fingerprint: String?) {
        let defaults = UserDefaults.standard
        return (defaults.string(forKey: pathKey), defaults.string(forKey: fingerprintKey))
    }

    private static var storedRegistrationMatchesCurrent: Bool {
        let stored = storedRegistration
        return stored.path == currentPath && stored.fingerprint == currentFingerprint
    }

    private static func rememberCurrentRegistration() {
        let defaults = UserDefaults.standard
        defaults.set(currentPath, forKey: pathKey)
        defaults.set(currentFingerprint, forKey: fingerprintKey)
    }

    private static func forgetRegistration() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: pathKey)
        defaults.removeObject(forKey: fingerprintKey)
    }

    /// Reads the current registration and repairs the path/identity metadata
    /// when an older copy or an updated ad-hoc build owns the login item.
    /// Returns an actionable issue instead of showing "enabled" ambiguously.
    static func refreshRegistration() -> (state: LoginItemState, issue: LoginItemIssue?) {
        let current = status
        switch current {
        case .enabled, .requiresApproval:
            if storedRegistrationMatchesCurrent {
                return (LoginItemState(status: current), nil)
            }
            do {
                let updated = try rebindCurrentCopy()
                return (LoginItemState(status: updated), nil)
            } catch let issue as LoginItemIssue {
                let after = status
                if after == .enabled || after == .requiresApproval {
                    // A record exists, but it could not be attributed to this
                    // copy. Do not present a misleading ON switch.
                    return (.unavailable, issue)
                }
                return (LoginItemState(status: after), issue)
            } catch {
                return (.unavailable, .registrationFailed(error.localizedDescription))
            }
        case .notFound:
            let stored = storedRegistration
            // Same code identity, different old path: the prior copy owns the
            // registration. Rebind it so moving the app keeps the user's choice.
            if let storedPath = stored.path, storedPath != currentPath,
               stored.fingerprint == currentFingerprint {
                do {
                    let updated = try rebindCurrentCopy()
                    return (LoginItemState(status: updated), nil)
                } catch let issue as LoginItemIssue {
                    let after = status
                    if after == .enabled || after == .requiresApproval {
                        return (.unavailable, issue)
                    }
                    return (LoginItemState(status: after), issue)
                } catch {
                    return (.unavailable, .registrationFailed(error.localizedDescription))
                }
            }
            return (.off, nil)
        case .notRegistered:
            return (.off, nil)
        @unknown default:
            return (.unavailable, nil)
        }
    }

    /// Registers the app at its current bundle path. `SMAppService` keeps one
    /// login item per bundle identifier; an older copy at another path blocks
    /// this call with "Operation not permitted" instead of moving the entry.
    @discardableResult
    static func setEnabled(_ enabled: Bool) throws -> SMAppService.Status {
        let service = SMAppService.mainApp
        let current = service.status
        if enabled {
            if current == .enabled || current == .requiresApproval {
                if storedRegistrationMatchesCurrent { return current }
                return try rebindCurrentCopy()
            }
            do {
                try service.register()
            } catch {
                if service.status == .notFound {
                    throw LoginItemIssue.blockedByAnotherCopy
                }
                throw LoginItemIssue.registrationFailed(error.localizedDescription)
            }
            let updated = service.status
            guard updated == .enabled || updated == .requiresApproval else {
                throw LoginItemIssue.registrationFailed(String(localized: "The system did not accept the login item."))
            }
            rememberCurrentRegistration()
            return updated
        }

        if current == .notFound || current == .notRegistered {
            forgetRegistration()
            return current
        }
        do {
            try service.unregister()
        } catch {
            if service.status == .notFound || service.status == .notRegistered {
                forgetRegistration()
                return service.status
            }
            throw LoginItemIssue.unregistrationFailed(error.localizedDescription)
        }
        let updated = service.status
        if updated == .enabled || updated == .requiresApproval {
            throw LoginItemIssue.unregistrationFailed(String(localized: "The login item is still enabled."))
        }
        forgetRegistration()
        return updated
    }

    /// Re-registers the current copy when metadata is missing or changed.
    /// The unregister step can only clear a record owned by the same code
    /// identity/path; a mismatch is reported as blocked instead of being hidden.
    private static func rebindCurrentCopy() throws -> SMAppService.Status {
        let service = SMAppService.mainApp
        do {
            try service.unregister()
        } catch {
            let after = service.status
            if after == .enabled || after == .requiresApproval {
                throw LoginItemIssue.blockedByAnotherCopy
            }
        }
        do {
            try service.register()
        } catch {
            if service.status == .notFound {
                throw LoginItemIssue.blockedByAnotherCopy
            }
            throw LoginItemIssue.registrationFailed(error.localizedDescription)
        }
        let updated = service.status
        guard updated == .enabled || updated == .requiresApproval else {
            throw LoginItemIssue.registrationFailed(String(localized: "The system did not accept the login item."))
        }
        rememberCurrentRegistration()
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

/// Recovery entry points used by the release/update checks (and by anyone who
/// needs to inspect the login item without opening the settings window).
/// Enabling is restricted to the installed Applications copy; status and
/// disabling must also work from an old path so a stale entry can be removed.
@MainActor
enum LoginItemCommand {
    enum Action {
        case status, enable, disable
    }

    static func requested(from arguments: [String]) -> Action? {
        if arguments.contains("--login-item-status") { return .status }
        if arguments.contains("--login-item-enable") { return .enable }
        if arguments.contains("--login-item-disable") { return .disable }
        return nil
    }

    static func run(_ action: Action) -> Int32 {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let bundle = Bundle.main.bundleURL.path
        let installed = LoginItemService.isInstalledInApplications
        do {
            switch action {
            case .status:
                let current = LoginItemService.status
                let registration = installed
                    ? LoginItemService.refreshRegistration()
                    : (state: LoginItemState(status: current), issue: nil as LoginItemIssue?)
                let issue = registration.issue.map { " issue=\($0)" } ?? ""
                print("login-item: state=\(registration.state) status=\(description(current)) raw=\(current.rawValue) inApplications=\(installed) bundle=\(bundle)\(issue)")
                return 0
            case .enable:
                guard installed else {
                    fputs("login-item: error=Install Launchpad in /Applications (or ~/Applications) before enabling.\n", stderr)
                    return 2
                }
                let updated = try LoginItemService.setEnabled(true)
                print("login-item: enabled state=\(LoginItemState(status: updated)) bundle=\(bundle)")
                return updated == .requiresApproval ? 3 : 0
            case .disable:
                let updated = try LoginItemService.setEnabled(false)
                print("login-item: disabled state=\(LoginItemState(status: updated)) bundle=\(bundle)")
                return 0
            }
        } catch let issue as LoginItemIssue {
            fputs("login-item: error=\(issue.localizedDescription)\n", stderr)
            return 1
        } catch {
            fputs("login-item: error=\(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static func description(_ status: SMAppService.Status) -> String {
        switch status {
        case .notRegistered: "notRegistered"
        case .enabled: "enabled"
        case .requiresApproval: "requiresApproval"
        case .notFound: "notFound"
        @unknown default: "unknown"
        }
    }
}
