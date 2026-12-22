import CryptoKit
import Foundation

enum UpdateFailure: LocalizedError {
    case finderSave, unavailable, package, signature, installation, identity, network, rollback, launchServices, relaunch
    var errorDescription: String? {
        switch self {
        case .finderSave: "Не удалось сохранить проверенный ZIP в «Загрузки». Проверьте права доступа и свободное место."
        case .unavailable: "В GitHub Releases пока нет стабильного выпуска для этого способа обновления macOS."
        case .package: "Пакет обновления неполный или не подходит для этой версии."
        case .signature: "Не удалось подтвердить подпись или целостность обновления."
        case .installation: "Не удалось заменить приложение. Проверьте права на папку и свободное место."
        case .identity: "Не удалось подтвердить издателя или разрешение macOS на запуск."
        case .network: "Не удалось получить обновление из GitHub Releases. Повторите позже."
        case .launchServices: "Служба запуска macOS недоступна. Обновление отложено, приложение не заменено."
        case .relaunch: "macOS не запустила обновление. Предыдущая версия восстановлена."
        case .rollback: "Не удалось выполнить откат. Предыдущая версия сохранена рядом с приложением."
        }
    }
}

struct ForkRelease: Equatable, Sendable {
    static let feed = URL(string: "https://api.github.com/repos/yarosla7/owa-widget/releases?per_page=100")!
    static let releases = "https://github.com/yarosla7/owa-widget/releases"
    static let appID = "com.owawidget.MacOwaWidget"
    enum Channel: String, Sendable {
        case automatic = "macos-v"
        case finder = "macos-manual-v"
    }
    let channel: Channel
    let version: String
    var tag: String { channel.rawValue + version }
    let archive: Asset
    let signature: Asset

    struct Asset: Decodable, Equatable, Sendable {
        let name: String
        let browser_download_url: String
        let size: Int
        let digest: String?
        let state: String
        func verify(_ data: Data) throws {
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard size == data.count, digest == "sha256:" + hash else { throw UpdateFailure.signature }
        }
    }
    private struct Release: Decodable {
        let tag_name: String
        let html_url: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    static func stable(_ version: String) -> Bool {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy {
            (1...6).contains($0.utf8.count) && ($0 == "0" || $0.first != "0") &&
                $0.utf8.allSatisfy { (48...57).contains($0) }
        }
    }

    static func select(_ data: Data, current: String, channel: Channel = .automatic) throws -> Self? {
        guard stable(current) else { throw UpdateFailure.package }
        let entries = try JSONDecoder().decode([Release].self, from: data)
        let prefix = channel.rawValue
        let candidates = entries.filter {
            !$0.draft && !$0.prerelease && $0.tag_name.hasPrefix(prefix) && stable(String($0.tag_name.dropFirst(prefix.count)))
        }
        guard Set(candidates.map(\.tag_name)).count == candidates.count else { throw UpdateFailure.package }
        guard let top = candidates.max(by: {
            $0.tag_name.compare($1.tag_name, options: .numeric) == .orderedAscending
        }) else { throw UpdateFailure.unavailable }
        let version = String(top.tag_name.dropFirst(prefix.count))
        guard top.html_url == releases + "/tag/" + top.tag_name else { throw UpdateFailure.package }
        guard UpdateVersionComparison.compare(version, current) == .orderedDescending else { return nil }
        let name = "OWAWidget-v\(version)-macos.zip"
        func asset(_ filename: String, signature: Bool = false) throws -> Asset {
            let matches = top.assets.filter { $0.name.lowercased() == filename.lowercased() }
            guard matches.count == 1, let a = matches.first, a.name == filename, a.state == "uploaded",
                  a.browser_download_url == releases + "/download/" + top.tag_name + "/" + filename,
                  signature ? a.size == 64 : (1...100_000_000).contains(a.size),
                  let digest = a.digest, digest.hasPrefix("sha256:"), digest.utf8.count == 71,
                  digest.dropFirst(7).allSatisfy({ $0.isASCII && $0.isHexDigit && !$0.isUppercase })
            else { throw UpdateFailure.package }
            return a
        }
        return try Self(channel: channel, version: version, archive: asset(name), signature: asset(name + ".sig", signature: true))
    }

    func authenticate(_ bytes: Data, pin: String) throws {
        try signature.verify(bytes)
        guard let raw = Data(base64Encoded: pin),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              let hash = archive.digest?.dropFirst(7),
              key.isValidSignature(bytes, for: Data("yarosla7/owa-widget\n\(tag)\n\(archive.name)\n\(hash)\n".utf8))
        else { throw UpdateFailure.signature }
    }
}

// One ephemeral session per request. Never share OWA cookies, trust exceptions or NTLM credentials.
final class ReleaseDownload: NSObject, URLSessionDownloadDelegate, Sendable {
    private let limit: Int
    init(limit: Int) { self.limit = limit }
    static func allowRedirect(from: URL, to: URL) -> Bool {
        from.absoluteString.hasPrefix(ForkRelease.releases + "/download/") &&
        to.scheme == "https" && to.host == "release-assets.githubusercontent.com" &&
        to.port == nil && to.user == nil && to.password == nil && to.fragment == nil &&
        to.path.hasPrefix("/github-production-release-asset/")
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let from = response.url, let to = request.url, Self.allowRedirect(from: from, to: to)
        else { completionHandler(nil); return }
        completionHandler(URLRequest(url: to))
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
            ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > limit || totalBytesExpectedToWrite > limit { downloadTask.cancel() }
    }

    static func get(_ url: URL, limit: Int) async throws -> Data {
        guard url == ForkRelease.feed || url.absoluteString.hasPrefix(ForkRelease.releases + "/download/")
        else { throw UpdateFailure.network }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = url == ForkRelease.feed ? 20 : 180
        config.httpAdditionalHeaders = ["User-Agent": "OWA-Widget", "Accept": url == ForkRelease.feed ? "application/vnd.github+json" : "application/octet-stream"]
        let guardrail = ReleaseDownload(limit: limit)
        let session = URLSession(configuration: config, delegate: guardrail, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (file, response) = try await session.download(for: URLRequest(url: url), delegate: guardrail)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let final = http.url, final == url || allowRedirect(from: url, to: final),
              let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0, size <= limit
        else { throw UpdateFailure.network }
        return try Data(contentsOf: file, options: .mappedIfSafe)
    }
    static func latest(current: String, channel: ForkRelease.Channel = .automatic) async throws -> ForkRelease? {
        try await ForkRelease.select(get(ForkRelease.feed, limit: 2*1024*1024), current: current, channel: channel)
    }
    static func fetch(_ asset: ForkRelease.Asset) async throws -> Data {
        guard let url = URL(string: asset.browser_download_url) else { throw UpdateFailure.package }
        return try await get(url, limit: asset.size)
    }
}
