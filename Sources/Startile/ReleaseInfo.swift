import Foundation

enum ReleaseInfo {
    static let repository = URL(string: "https://github.com/starryshmily/startile")!
    static let releases = repository.appendingPathComponent("releases")
    static let feedback = repository.appendingPathComponent("issues/new")
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.1"
    private static let latestRelease = URL(string: "https://api.github.com/repos/starryshmily/startile/releases/latest")!

    struct Version: Comparable {
        let major: Int
        let minor: Int
        let patch: Int

        init?(_ tag: String) {
            let number = tag.first == "v" || tag.first == "V" ? tag.dropFirst() : tag[...]
            let parts = number.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
                  let major = Int(parts[0]), let minor = Int(parts[1]), let patch = Int(parts[2]) else { return nil }
            self.major = major
            self.minor = minor
            self.patch = patch
        }

        static func < (lhs: Version, rhs: Version) -> Bool {
            (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
        }

        var text: String { "\(major).\(minor).\(patch)" }
    }

    enum CheckError: LocalizedError {
        case noRelease, invalidResponse, limited, http(Int)

        var errorDescription: String? {
            switch self {
            case .noRelease: "暂时找不到正式版本。"
            case .invalidResponse: "无法读取发布版本信息。"
            case .limited: "GitHub 暂时限制了查询次数，请稍后再试。"
            case .http(let status): "GitHub 发布服务返回 HTTP \(status)。"
            }
        }
    }

    private struct Release: Decodable {
        let tagName: String
        enum CodingKeys: String, CodingKey { case tagName = "tag_name" }
    }

    static func checkForUpdate() async throws -> Version? {
        var request = URLRequest(url: latestRelease, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CheckError.invalidResponse }
        switch http.statusCode {
        case 200: break
        case 404: throw CheckError.noRelease
        case 429: throw CheckError.limited
        case 403 where http.value(forHTTPHeaderField: "x-ratelimit-remaining") == "0": throw CheckError.limited
        default: throw CheckError.http(http.statusCode)
        }
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              let remote = Version(release.tagName), let current = Version(version) else { throw CheckError.invalidResponse }
        return remote > current ? remote : nil
    }
}
