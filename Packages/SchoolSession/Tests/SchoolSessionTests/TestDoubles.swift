import Foundation
import XCTest
@testable import SchoolSession

func fixture(_ name: String, type: String = "html") -> String {
    let url = Bundle.module.url(forResource: name, withExtension: type)!
    return try! String(contentsOf: url, encoding: .utf8)
}

extension SchoolHTTPResponse {
    static func page(_ text: String, cookie: String? = nil) -> Self {
        Self(headers: cookie.map { ["Set-Cookie": $0] } ?? [:], body: Data(text.utf8))
    }

    static func redirect(_ location: String, status: Int = 302, cookie: String? = nil) -> Self {
        var headers = ["Location": location]
        headers["Set-Cookie"] = cookie
        return Self(status: status, headers: headers)
    }
}

actor MockHTTPTransport: HTTPTransport {
    typealias Handler = @Sendable (SchoolHTTPRequest, Int) async throws -> SchoolHTTPResponse
    private let handler: Handler
    private(set) var requests: [SchoolHTTPRequest] = []

    init(handler: @escaping Handler) { self.handler = handler }

    init(_ steps: [SchoolHTTPResponse]) {
        handler = { _, index in
            guard steps.indices.contains(index) else { throw SchoolSyncError.unsupportedPortalResponse }
            return steps[index]
        }
    }

    func send(_ request: SchoolHTTPRequest) async throws -> SchoolHTTPResponse {
        requests.append(request)
        return try await handler(request, requests.count - 1)
    }
}

actor MockVerification: VerificationChallengeHandler {
    private(set) var challenges: [LoginChallenge] = []
    private(set) var received: [SchoolCookie] = []
    private let response: LoginChallengeResponse

    init(_ response: LoginChallengeResponse = .completed(cookies: [schoolCookie()])) {
        self.response = response
    }

    func handle(_ challenge: LoginChallenge, at url: URL, cookies: [SchoolCookie]) async throws -> LoginChallengeResponse {
        guard url.host == SchoolEndpoints.authHost else { throw SchoolSyncError.unsupportedPortalResponse }
        challenges.append(challenge)
        received = cookies
        return response
    }
}

struct MockPasskeys: PasskeyAssertionProvider {
    let result: PasskeyAssertion
    func assertion(for loginURL: URL) async throws -> PasskeyAssertion { result }
}

func schoolCookie(_ value: String = "FAKE_SECRET_COOKIE_12345") -> SchoolCookie {
    SchoolCookie(name: "JSESSIONID", value: value, host: "bkjx.wust.edu.cn", path: "/jsxsd")
}

func casCookie() -> SchoolCookie {
    SchoolCookie(name: "CASTGC", value: "synthetic-cas", host: "auth.wust.edu.cn", path: "/authserver")
}

// Public WUST response shapes with entirely synthetic cookie values.
enum PortalFixture {
    static let legacy = "https://auth.wust.edu.cn/lyuapServer/login?service=https%3A%2F%2Fbkjx.wust.edu.cn%2Fjsxsd%2F"
    static let modern = "https://auth.wust.edu.cn/authserver/login?service=https%3A%2F%2Fbkjx.wust.edu.cn%2Fjsxsd%2F"
    static let expired = "<script languge='javascript'>window.location.href='https://auth.wust.edu.cn/lyuapServer/login?service=https%3A%2F%2Fbkjx.wust.edu.cn%2Fjsxsd%2Fframework%2FblankPage.jsp'</script>"
    static let academic = SchoolCookie(name: "bzb_jsxsd", value: "portal-demo", host: SchoolEndpoints.academicHost, path: "/jsxsd")
    static let server = SchoolCookie(name: "SERVERID", value: "server-demo|1|2", host: SchoolEndpoints.academicHost)
    static let route = SchoolCookie(name: "route", value: "route-demo", host: SchoolEndpoints.authHost, path: "/authserver")
    static let source = SchoolCookie(name: "SOURCEID_TGC", value: "source-demo", host: SchoolEndpoints.authHost)
    static let handoff = [route, server, source, academic]
    static let academicHeader = "bzb_jsxsd=portal-demo; Path=/jsxsd; HttpOnly, SERVERID=server-demo|1|2; path=/"
    static let authHeader = "JSESSIONID=auth-demo; Path=/authserver; Secure; HttpOnly, route=route-demo; Path=/authserver"
}

struct MockEncryption: CASPasswordEncrypting {
    func encrypt(_ plaintext: Data, key: Data, iv: Data) throws -> Data {
        guard iv.count == 16, plaintext.count > 64, key == Data("0123456789abcdef".utf8) else {
            throw SchoolSyncError.unsupportedPortalResponse
        }
        return Data(repeating: 255, count: (plaintext.count / 16 + 1) * 16)
    }
}

func session(_ transport: MockHTTPTransport, store: InMemoryCredentialStore = InMemoryCredentialStore(),
             verification: any VerificationChallengeHandler = MockVerification(),
             passkeys: any PasskeyAssertionProvider = UnavailablePasskeyProvider()) -> SchoolSessionActor {
    let client = SchoolAuthClient(transport: transport, verification: verification, passkeys: passkeys,
                                  encryption: MockEncryption())
    return SchoolSessionActor(client: client, credentials: store)
}

func expectFailure(_ expected: SchoolSyncError, file: StaticString = #filePath, line: UInt = #line,
                   _ operation: () async throws -> Void) async {
    do {
        try await operation()
        XCTFail("Expected a typed failure", file: file, line: line)
    } catch {
        XCTAssertEqual(error as? SchoolSyncError, expected, file: file, line: line)
    }
}

/// A deliberately cancellation-insensitive server. No clock or arbitrary sleeps.
actor ResponseGate {
    private var arrival: CheckedContinuation<Void, Never>?
    private var release: CheckedContinuation<Void, Never>?
    private var entered = false

    func waitForRequest() async {
        if !entered { await withCheckedContinuation { arrival = $0 } }
    }

    func pause() async {
        entered = true
        arrival?.resume()
        arrival = nil
        await withCheckedContinuation { release = $0 }
    }

    func resume() {
        release?.resume()
        release = nil
    }
}

/// Model a locked Keychain without relying on the device lock state.
final class LockedCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private let backing = InMemoryCredentialStore()
    private var locked = false

    func setLocked(_ value: Bool) {
        lock.withLock { locked = value }
    }

    func load(for scope: SchoolAccountScope) throws -> Data? {
        guard !lock.withLock({ locked }) else { throw SchoolSyncError.storageFailure }
        return backing.load(for: scope)
    }

    func save(_ session: Data, for scope: SchoolAccountScope) throws {
        guard !lock.withLock({ locked }) else { throw SchoolSyncError.storageFailure }
        backing.save(session, for: scope)
    }

    func clear(for scope: SchoolAccountScope) throws {
        guard !lock.withLock({ locked }) else { throw SchoolSyncError.storageFailure }
        backing.clear(for: scope)
    }
}
