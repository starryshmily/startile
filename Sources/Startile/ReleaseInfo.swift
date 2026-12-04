import AppKit
import CryptoKit

enum ReleaseInfo {
    static let repository = URL(string: "https://github.com/starryshmily/startile")!
    static let releases = repository.appendingPathComponent("releases")
    static let feedback = repository.appendingPathComponent("issues/new")
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.8"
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
        case noRelease, invalidResponse, limited, http(Int), missingPackage, invalidPackage, installationFailed

        var errorDescription: String? {
            switch self {
            case .noRelease: "暂时找不到正式版本。"
            case .invalidResponse: "无法读取发布版本信息。"
            case .limited: "GitHub 暂时限制了查询次数，请稍后再试。"
            case .http(let status): "GitHub 发布服务返回 HTTP \(status)。"
            case .missingPackage: "此版本缺少可验证的更新包。"
            case .invalidPackage: "更新包校验失败，请重新检查更新。"
            case .installationFailed: "无法替换当前应用，请将 Startile 放到可写入的位置后重试。"
            }
        }
    }

    private struct Release: Decodable {
        let tagName: String
        let assets: [Asset]
        enum CodingKeys: String, CodingKey { case tagName = "tag_name", assets }
    }

    private struct Asset: Decodable {
        let name: String
        let digest: String?
        let size: Int
    }

    struct Update: Equatable {
        let version: Version
        let downloadURL: URL
        let digest: String
        let size: Int
    }

    struct Download {
        let update: Update
        let directory: URL
        var archive: URL { directory.appendingPathComponent("Startile.zip") }

        func discard() { try? FileManager.default.removeItem(at: directory) }
    }

    static func checkForUpdate(currentVersion: String = version) async throws -> Update? {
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
              let remote = Version(release.tagName), let current = Version(currentVersion) else { throw CheckError.invalidResponse }
        guard remote > current else { return nil }
        let name = "Startile-\(remote.text).zip"
        guard let asset = release.assets.first(where: { $0.name == name }),
              let digest = asset.digest, digest.hasPrefix("sha256:"),
              digest.count == 71, digest.dropFirst(7).allSatisfy(\.isHexDigit),
              (1...50_000_000).contains(asset.size) else { throw CheckError.missingPackage }
        let downloadURL = releases.appendingPathComponent("download")
            .appendingPathComponent(release.tagName).appendingPathComponent(name)
        return Update(version: remote, downloadURL: downloadURL, digest: String(digest.dropFirst(7)).lowercased(), size: asset.size)
    }

    static func download(_ update: Update) async throws -> Download {
        let (temporary, response) = try await URLSession.shared.download(from: update.downloadURL)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw CheckError.invalidPackage }
        let data = try Data(contentsOf: temporary, options: .mappedIfSafe)
        guard data.count == update.size else { throw CheckError.invalidPackage }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == update.digest else { throw CheckError.invalidPackage }
        try Task.checkCancellation()
        let result = Download(update: update, directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("Startile-\(UUID().uuidString)", isDirectory: true))
        do {
            try FileManager.default.createDirectory(at: result.directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            try FileManager.default.moveItem(at: temporary, to: result.archive)
            return result
        } catch {
            result.discard()
            throw error
        }
    }

    static func install(_ download: Download, at appURL: URL, relaunch: Bool = true) async throws {
        let staged = try await Task.detached(priority: .userInitiated) {
            try stage(download, nextTo: appURL)
        }.value
        var preserveBackup = false
        defer { if !preserveBackup { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) } }
        try Task.checkCancellation()
        guard exchange(appURL, staged) else { throw CheckError.installationFailed }
        if relaunch {
            do {
                // The app has already been atomically replaced. Start a new instance at the same path.
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.createsNewApplicationInstance = true
                _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
            } catch {
                preserveBackup = !exchange(appURL, staged)
                throw CheckError.installationFailed
            }
        }
    }

    private static func stage(_ download: Download, nextTo appURL: URL) throws -> URL {
        let fm = FileManager.default
        guard appURL.pathExtension == "app", Bundle(url: appURL)?.bundleIdentifier == "local.startile.Startile",
              (try appURL.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink != true else {
            throw CheckError.installationFailed
        }
        let staging = appURL.deletingLastPathComponent()
            .appendingPathComponent(".Startile-update-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            guard try run("/usr/bin/ditto", ["-x", "-k", download.archive.path, staging.path]) else { throw CheckError.invalidPackage }
            let app = staging.appendingPathComponent("Startile.app")
            guard (try app.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink != true,
                  let bundle = Bundle(url: app), bundle.bundleIdentifier == "local.startile.Startile",
                  bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == download.update.version.text,
                  try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R=identifier \"local.startile.Startile\"", app.path])
            else { throw CheckError.invalidPackage }
            return app
        } catch {
            try? fm.removeItem(at: staging)
            if let error = error as? CheckError { throw error }
            throw CheckError.installationFailed
        }
    }

    private static func run(_ executable: String, _ arguments: [String]) throws -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    private static func exchange(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.withUnsafeFileSystemRepresentation { left in
            rhs.withUnsafeFileSystemRepresentation { right in
                guard let left, let right else { return false }
                return renameatx_np(AT_FDCWD, left, AT_FDCWD, right, UInt32(RENAME_SWAP)) == 0
            }
        }
    }
}
