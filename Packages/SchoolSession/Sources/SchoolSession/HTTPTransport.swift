import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Use the same mobile identity for the school page and subsequent native requests.
public enum SchoolHTTPIdentity {
    public static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    public static let acceptLanguage = "zh-CN,zh;q=0.9"
}

public struct SchoolHTTPRequest: Sendable, CustomStringConvertible {
    public let url: URL
    public let method: String
    public let headers: [String: String]
    public let body: Data?
    public var description: String { "SchoolHTTPRequest(redacted)" }

    init(url: URL, form: [String: String]? = nil, cookie: String? = nil, referer: URL? = nil) {
        self.init(url: url, fields: form.map { values in
            values.keys.sorted().map { SchoolFormField(name: $0, value: values[$0] ?? "") }
        }, cookie: cookie, referer: referer)
    }

    /// The order and repetition of `form` reach the server unchanged.
    init(url: URL, fields form: [SchoolFormField]?, cookie: String? = nil, referer: URL? = nil) {
        self.url = url
        method = form == nil ? "GET" : "POST"
        var fields = ["Accept": "text/html, application/json", "Cache-Control": "no-store",
                      "User-Agent": SchoolHTTPIdentity.userAgent, "Accept-Language": SchoolHTTPIdentity.acceptLanguage]
        if let cookie, !cookie.isEmpty { fields["Cookie"] = cookie }
        if let referer { fields["Referer"] = referer.absoluteString }
        if let form {
            fields["Origin"] = "https://" + (url.host ?? "")
            fields["Content-Type"] = "application/x-www-form-urlencoded; charset=UTF-8"
            let encoded = form.map { Self.encode($0.name) + "=" + Self.encode($0.value) }.joined(separator: "&")
            body = Data(encoded.utf8)
        } else {
            body = nil
        }
        headers = fields
    }

    private static func encode(_ text: String) -> String {
        let safe = CharacterSet(charactersIn: "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ-._~")
        return text.addingPercentEncoding(withAllowedCharacters: safe) ?? ""
    }
}

public struct SchoolHTTPResponse: Sendable, CustomStringConvertible {
    public let status: Int
    public let headers: [String: String]
    public let body: Data
    public var description: String { "SchoolHTTPResponse(\(status))" }

    public init(status: Int = 200, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    func text() throws -> String {
        guard body.count <= 12_000_000, let text = String(data: body, encoding: .utf8) else {
            throw SchoolSyncError.parseFailure
        }
        return text
    }
}

/// One request, one response. Never automatically follow Location, use a shared
/// cookie jar or retry an authentication submission in a transport implementation.
public protocol HTTPTransport: Sendable {
    func send(_ request: SchoolHTTPRequest) async throws -> SchoolHTTPResponse
}

public struct URLSessionHTTPTransport: HTTPTransport {
    public init() {}

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    public func send(_ request: SchoolHTTPRequest) async throws -> SchoolHTTPResponse {
        guard SchoolEndpoints.allowed(request.url) else { throw SchoolSyncError.unsupportedPortalResponse }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 40
        let session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var message = URLRequest(url: request.url)
        message.httpShouldHandleCookies = false
        message.httpMethod = request.method
        message.allHTTPHeaderFields = request.headers
        message.httpBody = request.body
        do {
            let (data, response) = try await session.data(for: message)
            guard let response = response as? HTTPURLResponse, response.url == request.url else {
                throw SchoolSyncError.unsupportedPortalResponse
            }
            var headers: [String: String] = [:]
            for key in ["Location", "Set-Cookie"] { headers[key] = response.value(forHTTPHeaderField: key) }
            return SchoolHTTPResponse(status: response.statusCode, headers: headers, body: data)
        } catch {
            throw SchoolSyncError.sanitized(error)
        }
    }
}

enum SchoolEndpoints {
    static let authHost = "auth.wust.edu.cn"
    static let academicHost = "bkjx.wust.edu.cn"
    static let service = URL(string: "https://bkjx.wust.edu.cn/jsxsd/")!
    static let login = URL(string: "https://auth.wust.edu.cn/authserver/login")!
        .appending(queryItems: [URLQueryItem(name: "service", value: service.absoluteString)])
    static let legacyLoginPath = "/lyuapServer/login"
    static let logout = URL(string: "https://auth.wust.edu.cn/authserver/logout")!
    static let probe = service.appendingPathComponent("framework/blankPage.jsp")
    static let identity = service.appendingPathComponent("grxx/xsxx")
    static let timetable = service.appendingPathComponent("xskb/xskb_list.do")
    static let calendar = service.appendingPathComponent("framework/main_index_loadkb.jsp")
    static let gradeQuery = service.appendingPathComponent("kscj/cjcx_query")
    static let gradeList = service.appendingPathComponent("kscj/cjcx_list")

    static func cleanPath(_ path: String) -> Bool {
        !path.contains("%") && !path.contains("\\") && !path.split(separator: "/").contains { $0 == "." || $0 == ".." }
    }

    // Inspect the original path before URL resolution can remove a dot segment.
    static func redirect(_ location: String, from page: URL) -> URL? {
        guard let raw = URLComponents(string: location), cleanPath(raw.percentEncodedPath) else { return nil }
        return URL(string: location, relativeTo: page)?.absoluteURL
    }

    static func allowed(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.fragment == nil,
              url.port == nil || url.port == 443,
              let path = URLComponents(url: url, resolvingAgainstBaseURL: true)?.percentEncodedPath,
              cleanPath(path) else { return false }
        switch url.host {
        case authHost: return path.hasPrefix("/authserver/") || path.hasPrefix("/lyuapServer/")
        case academicHost: return path.hasPrefix("/jsxsd/")
        default: return false
        }
    }

    static func callbackTicket(_ url: URL) -> String? {
        guard allowed(url), url.host == academicHost, url.port == service.port,
              url.path(percentEncoded: true) == service.path(percentEncoded: true),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems,
              items.count == 1, items[0].name == "ticket", let value = items[0].value,
              value.utf8.count <= 2048, value.wholeMatch(of: /ST-[A-Za-z0-9._~-]+/) != nil,
              url.query(percentEncoded: true) == "ticket=" + value else { return nil }
        return value
    }

    static func isCASLogin(_ url: URL, requireService: Bool = false) -> Bool {
        guard allowed(url), url.host == authHost,
              [login.path, legacyLoginPath].contains(url.path(percentEncoded: true)) else { return false }
        return (!requireService && url.query == nil) || URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems ==
            URLComponents(url: login, resolvingAgainstBaseURL: false)?.queryItems
    }

    // Only these landing pages can follow a ticket. Never turn a server-supplied
    // Location into an arbitrary authenticated portal action.
    static func isAcademicLanding(_ url: URL) -> Bool {
        guard allowed(url), url.host == academicHost, url.query == nil else { return false }
        return ["/jsxsd/", "/jsxsd/framework/main.jsp", "/jsxsd/framework/xsMain.jsp",
                "/jsxsd/framework/xsMain_new.jsp"].contains(url.path(percentEncoded: true))
    }

    static func isLoginPage(_ url: URL) -> Bool {
        guard url.scheme == "https", url.port == nil || url.port == 443,
              url.user == nil, url.password == nil, cleanPath(url.path(percentEncoded: true)) else { return false }
        let path = url.path.lowercased().prefix { $0 != ";" }
        switch url.host {
        case authHost: return ["/authserver/login", "/lyuapserver/login"].contains(String(path))
        case academicHost:
            return path == "/jsxsd/sso.jsp" || path == "/jsxsd/login"
                || path.hasPrefix("/jsxsd/login.") || path.hasPrefix("/jsxsd/login/")
        case "atrust.wust.edu.cn": return true
        default: return false
        }
    }
}
