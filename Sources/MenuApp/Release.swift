import Foundation
import os

/// Releases use the stable subset of SemVer. No prerelease, build suffix,
/// leading zero, path separator or other free-form text reaches a process.
nonisolated struct StableVersion: Comparable, Codable, Sendable, CustomStringConvertible {
    let description: String
    private let components: [Int]

    init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard text.utf8.count <= 32, parts.count == 3 else { return nil }
        let numbers = parts.compactMap { part -> Int? in
            guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }),
                let number = Int(part), String(number) == part
            else { return nil }
            return number
        }
        guard numbers.count == 3 else { return nil }
        description = text
        components = numbers
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.components.lexicographicallyPrecedes(rhs.components)
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        guard let version = Self(try box.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: box, debugDescription: "Expected stable version")
        }
        self = version
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        try box.encode(description)
    }

    static var current: Self {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return StableVersion(version ?? "") ?? StableVersion("0.0.0")!
    }
}

/// Tiny release asset served by GitHub's public /releases/latest route.
/// No executable URLs, paths or shell fragments are accepted from the file.
nonisolated struct Release: Codable, Equatable, Sendable {
    let version: StableVersion
    let driver: StableVersion
    let sourceSHA256: String
    let caskSHA256: String
    let draft: Bool
    let prerelease: Bool

    static func digest(_ hex: String) -> Bool {
        hex.utf8.count == 64 && hex.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func parse(_ bytes: Data) throws -> Release {
        guard bytes.count <= 4096, let release = try? JSONDecoder().decode(Self.self, from: bytes),
            !release.draft, !release.prerelease, digest(release.sourceSHA256), digest(release.caskSHA256)
        else { throw UpdateIssue.manifest }
        return release
    }
}

nonisolated enum UpdateIssue: String, Error {
    case offline = "网络不可用"
    case manifest = "版本信息无效"
    case pending = "安装源尚未同步"
    case local = "安装来源不符"
    case unavailable = "未找到 Homebrew"
    case space = "可用空间不足"
    case busy = "麦克风正在使用"
    case changed = "安装源有本地更改"
    case denied = "未获安装授权"
    case integrity = "校验未通过"
    case build = "编译未完成"
    case upgrade = "未能更新"
    case relaunch = "请重新打开应用"
}

nonisolated struct CheckSchedule {
    static let day: TimeInterval = 24 * 60 * 60
    static func due(last: Date?, failures: Int, now: Date) -> TimeInterval {
        guard let last else { return 0 }
        let delay = day * Double(1 << min(3, max(0, failures - 1)))
        // A clock adjustment must not suppress checks for months.
        return max(0, min(delay, delay - now.timeIntervalSince(last)))
    }
}

private nonisolated final class ReleaseRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    // Pin the semantic version in GitHub's tagged asset URL. A release
    // containing an old copy of update.json must not trigger an installation.
    private let resolved = OSAllocatedUnfairLock<StableVersion?>(initialState: nil)
    var version: StableVersion? { resolved.withLock { $0 } }

    static func taggedVersion(_ url: URL) -> StableVersion? {
        guard url.host?.lowercased() == "github.com", url.query == nil else { return nil }
        let path = url.path.split(separator: "/")
        guard path.count == 6, path[0].lowercased() == "misakago", path[1] == "dji-vibe-mic",
            path[2] == "releases", path[3] == "download", path[4].first == "v", path[5] == "update.json"
        else { return nil }
        return StableVersion(String(path[4].dropFirst()))
    }

    static func allows(_ url: URL, from host: String?) -> Bool {
        guard url.scheme == "https", url.port == nil, url.user == nil, url.password == nil,
            url.fragment == nil, let target = url.host?.lowercased()
        else { return false }
        if target == "github.com" {
            return host == "github.com" && taggedVersion(url) != nil
        }
        return host == "github.com"
            && ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(target)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let url = request.url, Self.allows(url, from: response.url?.host?.lowercased()) else {
            completionHandler(nil)
            return
        }
        if let tag = Self.taggedVersion(url) {
            resolved.withLock { $0 = tag }
        }
        completionHandler(request)
    }
}

nonisolated enum ReleaseFeed {
    struct Response: Sendable { let release: Release; let etag: String? }
    static func accepts(_ redirect: URL, from: String = "github.com") -> Bool {
        ReleaseRedirects.allows(redirect, from: from)
    }
    static func verified(_ release: Release, tag: StableVersion?, etag: String?) throws -> Response {
        guard tag == release.version else { throw UpdateIssue.manifest }
        return Response(release: release, etag: (etag?.utf8.count ?? 0) <= 200 ? etag : nil)
    }
    static func fetch(cached: Release?, etag: String?) async throws -> Response {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 9
        config.timeoutIntervalForResource = 18
        config.waitsForConnectivity = false
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let redirects = ReleaseRedirects()
        let session = URLSession(configuration: config, delegate: redirects, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let endpoint = URL(string: ProjectLinks.repository + "/releases/latest/download/update.json")!
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("dji-vibe-mic", forHTTPHeaderField: "User-Agent")
        request.setValue("*", forHTTPHeaderField: "Accept-Language")
        request.setValue("application/octet-stream, application/json", forHTTPHeaderField: "Accept")
        if let etag, cached != nil, etag.utf8.count <= 200, !etag.contains(where: { $0.isNewline }) {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let (stream, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw UpdateIssue.offline }
        if http.statusCode == 304, let cached {
            return try verified(cached, tag: redirects.version, etag: etag)
        }
        guard http.statusCode == 200 else { throw UpdateIssue.offline }
        guard http.expectedContentLength <= 4096 else { throw UpdateIssue.manifest }
        var data = Data()
        for try await byte in stream {
            guard data.count < 4096 else { throw UpdateIssue.manifest }
            data.append(byte)
        }
        return try verified(
            Release.parse(data), tag: redirects.version, etag: http.value(forHTTPHeaderField: "ETag"))
    }
}
