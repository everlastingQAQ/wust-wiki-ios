import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Cookies are always sent over HTTPS and confined to one exact portal host.
public struct SchoolCookie: Codable, Sendable, Equatable, CustomStringConvertible {
    public let name, value, host, path: String
    public let expires: Date?
    public var description: String { "SchoolCookie(redacted)" }

    public init(name: String, value: String, host: String, path: String = "/", expires: Date? = nil) {
        self.name = name
        self.value = value
        self.host = host.lowercased()
        self.path = path
        self.expires = expires
    }

    // A browser may also return saved usernames, preferences and analytics cookies.
    // Only the authentication and academic session identifiers may cross a restart.
    var isSessionIdentifier: Bool {
        switch host {
        case SchoolEndpoints.authHost: ["JSESSIONID", "SESSION", "CAS", "TGC", "CASTGC"].contains(name)
        case SchoolEndpoints.academicHost: ["JSESSIONID", "SESSION"].contains(name)
        default: false
        }
    }

    var valid: Bool {
        [SchoolEndpoints.authHost, SchoolEndpoints.academicHost].contains(host)
            && (expires?.timeIntervalSinceReferenceDate.isFinite ?? true)
            && path.hasPrefix("/") && path.utf8.count <= 2048
            && path.utf8.allSatisfy { (33...126).contains($0) && $0 != 59 && $0 != 92 }
            && name.utf8.count <= 256 && name.wholeMatch(of: /[a-zA-Z0-9_.$~-]+/) != nil
            && value.utf8.count <= 8192
            && value.utf8.allSatisfy { (33...126).contains($0) && $0 != 34 && $0 != 44 && $0 != 59 && $0 != 92 }
    }

    func applies(to url: URL, now: Date) -> Bool {
        guard valid, url.scheme == "https", url.host == host, expires.map({ $0 > now }) ?? true else { return false }
        let requestPath = url.path(percentEncoded: true)
        return requestPath == path || requestPath.hasPrefix(path.hasSuffix("/") ? path : path + "/")
    }
}

struct SchoolCookieJar: Sendable {
    private(set) var cookies: [SchoolCookie] = []

    // WebKit returns a full snapshot, including preferences and obsolete cookies.
    // Import into an empty jar so a cookie deleted in the browser stays deleted.
    static func browserSnapshot(_ items: [SchoolCookie], now: Date = Date()) throws -> Self {
        var jar = Self()
        try jar.merge(items.filter(\.valid), now: now)
        return jar
    }

    var hasLoginCandidate: Bool {
        hasSession(for: SchoolEndpoints.probe) || hasSession(for: SchoolEndpoints.login)
    }

    func authOnly() throws -> Self {
        var clean = Self()
        let now = Date()
        try clean.merge(cookies.filter { $0.applies(to: SchoolEndpoints.login, now: now) }, now: now)
        guard clean.hasSession(for: SchoolEndpoints.login, now: now) else { throw SchoolSyncError.sessionExpired }
        return clean
    }

    func hasSession(for url: URL, now: Date = Date()) -> Bool {
        cookies.contains { $0.isSessionIdentifier && $0.applies(to: url, now: now) }
    }

    mutating func merge(_ incoming: [SchoolCookie], now: Date = Date()) throws {
        cookies.removeAll { ($0.expires ?? .distantFuture) <= now }
        for cookie in incoming {
            guard cookie.valid else { throw SchoolSyncError.unsupportedPortalResponse }
            cookies.removeAll { $0.name == cookie.name && $0.path == cookie.path && $0.host == cookie.host }
            if !cookie.value.isEmpty, cookie.expires ?? .distantFuture > now {
                cookies.append(cookie)
            }
        }
        guard cookies.count <= 100 else { throw SchoolSyncError.unsupportedPortalResponse }
    }

    mutating func receive(_ response: SchoolHTTPResponse, at url: URL, now: Date = Date()) throws {
        guard let raw = response.header("Set-Cookie"), let host = url.host else { return }
        guard raw.utf8.count <= 128_000 else { throw SchoolSyncError.unsupportedPortalResponse }
        // URLSession may combine multiple Set-Cookie fields. An Expires date contains
        // a comma, so only split before another cookie name followed by '='.
        let fields = raw.replacingOccurrences(of: #",\s*(?=[^=;,\s]+=)"#, with: "\n", options: .regularExpression)
        for line in fields.split(separator: "\n") {
            let cookies = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": String(line)], for: url)
            for cookie in cookies {
                let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                guard domain == host || domain == "wust.edu.cn" else { continue }
                var expiry = cookie.expiresDate
                if let age = cookie.properties?[.maximumAge], let seconds = TimeInterval(String(describing: age)) {
                    expiry = now.addingTimeInterval(seconds)
                }
                let scoped = SchoolCookie(name: cookie.name, value: cookie.value, host: host,
                                          path: cookie.path, expires: expiry)
                if scoped.valid { try merge([scoped], now: now) }
            }
        }
    }

    func header(for url: URL, now: Date = Date()) -> String? {
        let matches = cookies.filter { $0.applies(to: url, now: now) }
            .sorted { $0.path.count > $1.path.count }
        return matches.isEmpty ? nil : matches.map { $0.name + "=" + $0.value }.joined(separator: "; ")
    }
}
