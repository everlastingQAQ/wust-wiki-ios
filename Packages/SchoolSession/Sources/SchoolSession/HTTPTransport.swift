import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct SchoolHTTPRequest: Sendable, CustomStringConvertible {
    public let url: URL
    public let method: String
    public let headers: [String: String]
    public let body: Data?
    public var description: String { "SchoolHTTPRequest(redacted)" }

    init(url: URL, form: [String: String]? = nil, cookie: String? = nil, referer: URL? = nil) {
        self.url = url
        method = form == nil ? "GET" : "POST"
        var fields = ["Accept": "text/html, application/json", "Cache-Control": "no-store"]
        if let cookie, !cookie.isEmpty { fields["Cookie"] = cookie }
        if let referer { fields["Referer"] = referer.absoluteString }
        if let form {
            fields["Origin"] = "https://" + (url.host ?? "")
            fields["Content-Type"] = "application/x-www-form-urlencoded; charset=UTF-8"
            let encoded = form.keys.sorted().map { key in
                Self.encode(key) + "=" + Self.encode(form[key] ?? "")
            }.joined(separator: "&")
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
    static let logout = URL(string: "https://auth.wust.edu.cn/authserver/logout")!
    static let probe = service.appendingPathComponent("framework/blankPage.jsp")
    static let identity = service.appendingPathComponent("grxx/xsxx")
    static let timetable = service.appendingPathComponent("xskb/xskb_list.do")
    static let calendar = service.appendingPathComponent("framework/main_index_loadkb.jsp")
    static let gradeQuery = service.appendingPathComponent("kscj/cjcx_query")
    static let gradeList = service.appendingPathComponent("kscj/cjcx_list")

    static func allowed(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.fragment == nil,
              url.port == nil || url.port == 443,
              let path = URLComponents(url: url, resolvingAgainstBaseURL: true)?.percentEncodedPath,
              !path.contains("%"), !path.contains("\\"), !path.contains("..") else { return false }
        switch url.host {
        case authHost: return path.hasPrefix("/authserver/")
        case academicHost: return path.hasPrefix("/jsxsd/")
        default: return false
        }
    }

    static func isCallback(_ url: URL) -> Bool {
        guard allowed(url), url.host == academicHost, url.path(percentEncoded: true) == service.path(percentEncoded: true),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems,
              items.count == 1, items[0].name == "ticket", let value = items[0].value else { return false }
        return value.wholeMatch(of: /ST-[A-Za-z0-9._~-]+/) != nil
    }
}
