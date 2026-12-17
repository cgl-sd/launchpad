import Foundation
import Observation

@MainActor @Observable
final class UpdateChecker {
    enum Status: Equatable {
        case idle, checking, current, available(String), failed(String)
    }

    private struct Release: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
    }

    static let releasesPage = URL(string: "https://github.com/cgl-sd/launchpad/releases/latest")!
    private static let endpoint = URL(string: "https://api.github.com/repos/cgl-sd/launchpad/releases/latest")!
    let installedVersion: String
    private(set) var status: Status = .idle

    init(installedVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") {
        self.installedVersion = installedVersion
    }

    func check() {
        guard status != .checking else { return }
        status = .checking
        Task {
            var request = URLRequest(url: Self.endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Launchpad/\(installedVersion)", forHTTPHeaderField: "User-Agent")
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                status = result(for: data, statusCode: (response as? HTTPURLResponse)?.statusCode)
            } catch {
                status = .failed("无法连接 GitHub，请检查网络后重试")
            }
        }
    }

    func result(for data: Data, statusCode: Int?) -> Status {
        switch statusCode {
        case 200: break
        case 404: return .failed("未找到公开的正式版本")
        case 403, 429: return .failed("GitHub 暂时限制了请求，请稍后重试")
        default: return .failed("无法获取更新，请稍后重试")
        }
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              !release.draft, !release.prerelease,
              let latest = Self.components(release.tag_name),
              let installed = Self.components(installedVersion) else {
            return .failed("无法识别版本信息，请查看发布页")
        }
        return installed.lexicographicallyPrecedes(latest) ? .available(release.tag_name) : .current
    }

    // Compare v1.10 numerically with 1.9.0 and treat 1.0 and 1.0.0 as equal.
    private static func components(_ version: String) -> [Int]? {
        let number = version.dropFirst(version.first == "v" || version.first == "V" ? 1 : 0)
        let parts = number.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var values = [0, 0, 0]
        for (index, part) in parts.enumerated() {
            guard part.allSatisfy(\.isNumber), let value = Int(part) else { return nil }
            values[index] = value
        }
        return values
    }
}
