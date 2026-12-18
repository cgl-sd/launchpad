import Foundation
import Observation
import Sparkle

/// Sparkle owns scheduling, verification and installation. Both entry points
/// present the same session inline, without opening an updater window.
@MainActor @Observable
final class UpdateChecker: NSObject, SPUUserDriver {
    static let shared = UpdateChecker()
    static let installedVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    @ObservationIgnored private lazy var updater = SPUUpdater(
        hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: nil
    )
    private var proceed: (() -> Void)?
    @ObservationIgnored private var reset: Task<Void, Never>?
    private var expected: UInt64 = 0
    private var received: UInt64 = 0
    private(set) var message = ""
    private(set) var action: String? = "检查更新"
    private var inLauncher = false
    var showsLauncherStatus: Bool { inLauncher && (!message.isEmpty || proceed != nil) }

    func start() {
        do { try updater.start() }
        catch { finish("无法启动更新服务") }
    }

    func checkInLauncher() {
        inLauncher = true
        if message.isEmpty && proceed == nil { perform(inLauncher: true) }
    }

    func perform(inLauncher: Bool) {
        self.inLauncher = inLauncher
        if let proceed {
            present("正在准备…")
            proceed()
        } else if action != nil {
            guard updater.canCheckForUpdates else {
                finish("后台更新中")
                return
            }
            present("正在检查…")
            updater.checkForUpdates()
        }
    }

    private func present(_ message: String, action: String? = nil, proceed: (() -> Void)? = nil) {
        reset?.cancel()
        reset = nil
        self.message = message
        self.action = action
        self.proceed = proceed
    }

    private func finish(_ result: String) {
        present(result, action: result.isEmpty ? "检查更新" : nil)
        guard !result.isEmpty else { return }
        reset = Task {
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            present("", action: "检查更新")
        }
    }

    func show(_ request: SPUUpdatePermissionRequest,
              reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        present("正在检查…")
    }

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard !appcastItem.isInformationOnlyUpdate else {
            finish("此版本需手动更新")
            reply(.dismiss)
            return
        }
        // Never terminate the app just because a version check was requested.
        if state.stage == .installing {
            showReady(toInstallAndRelaunch: reply)
        } else if state.userInitiated {
            present("正在准备更新…")
            reply(.install)
        } else {
            // Sparkle already handles unattended updates. Defer any exception
            // requiring interaction until the next explicit check.
            reply(.dismiss)
        }
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        let reason = (error as NSError).userInfo[SPUNoUpdateFoundReasonKey] as? NSNumber
        switch reason.flatMap({ SPUNoUpdateFoundReason(rawValue: $0.int32Value) }) {
        case .onLatestVersion, .onNewerThanLatestVersion: finish("已是最新版")
        default: finish("暂无适用更新")
        }
        acknowledgement()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        NSLog("Sparkle: %@", error.localizedDescription)
        finish("更新失败，请稍后重试")
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        expected = 0
        received = 0
        present("正在下载…")
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        expected = expectedContentLength
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += length
        guard expected > 0 else { return }
        let percent = Int((100 * min(1, Double(received) / Double(expected))).rounded())
        message = "正在下载 \(percent)%"
    }

    func showDownloadDidStartExtractingUpdate() { present("正在准备安装…") }
    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        present("", action: "安装并重启", proceed: { reply(.install) })
    }

    func showInstallingUpdate(withApplicationTerminated terminated: Bool,
                              retryTerminatingApplication retry: @escaping () -> Void) {
        present("正在安装…")
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        finish("已安装更新")
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        if reset == nil { finish("") }
    }
}
