import Foundation

/// Immutable dependencies. Each login gets a new connection and an empty cookie jar.
public struct SchoolAuthClient: Sendable {
    public static func allowsVerificationNavigation(to url: URL) -> Bool {
        guard let raw = URLComponents(url: url, resolvingAgainstBaseURL: false),
              SchoolEndpoints.cleanPath(raw.percentEncodedPath),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return false }
        parts.fragment = nil
        guard let target = parts.url else { return false }
        return SchoolEndpoints.allowed(target)
    }

    public static func canFinishVerification(at url: URL) -> Bool {
        guard allowsVerificationNavigation(to: url), url.host == SchoolEndpoints.academicHost,
              !SchoolEndpoints.isLoginPage(url) else { return false }
        return URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems?.contains {
            $0.name.lowercased() == "ticket"
        } != true
    }

    public static func verificationCookies(_ items: [SchoolCookie]) -> [SchoolCookie]? {
        guard let jar = try? SchoolCookieJar.browserSnapshot(items), jar.hasLoginCandidate else { return nil }
        return jar.cookies
    }

    let transport: any HTTPTransport
    let verification: any VerificationChallengeHandler
    let passkeys: any PasskeyAssertionProvider
    let encryption: (any CASPasswordEncrypting)?

    public init(transport: any HTTPTransport = URLSessionHTTPTransport(),
                verification: any VerificationChallengeHandler = RequireHumanVerification(),
                passkeys: any PasskeyAssertionProvider = UnavailablePasskeyProvider(),
                encryption: (any CASPasswordEncrypting)? = nil) {
        self.transport = transport
        self.verification = verification
        self.passkeys = passkeys
        self.encryption = encryption
    }

    func remoteLogout(cookies: SchoolCookieJar) async {
        let url = SchoolEndpoints.logout
        guard cookies.hasSession(for: url), let header = cookies.header(for: url) else { return }
        _ = try? await transport.send(SchoolHTTPRequest(url: url, cookie: header))
    }
}

actor SchoolConnection {
    let client: SchoolAuthClient
    private(set) var jar: SchoolCookieJar
    private(set) var diagnostics: SchoolLoginDiagnostics?
    /// The cookies that last produced an accepted academic page. A later format error does not
    /// make them wrong, and a candidate that never opened a page is not among them.
    private(set) var confirmedJar: SchoolCookieJar?
    /// Set only once a response from the expected address was accepted by the cookie policy.
    private(set) var lastStatus: Int?

    // Confined to one live login and its first read. Neither value enters a snapshot.
    private struct Bootstrap {
        let expectedAccount: String?
        var redeemedTicket: String?
    }
    private var bootstrap: Bootstrap?

    init(client: SchoolAuthClient, jar: SchoolCookieJar = SchoolCookieJar(), diagnostics: SchoolLoginDiagnostics? = nil) {
        self.client = client
        self.jar = jar
        self.diagnostics = diagnostics
    }

    func request(_ url: URL, form: [String: String]? = nil, referer: URL? = nil,
                 authenticating: Bool = false) async throws -> SchoolHTTPResponse {
        try await send(SchoolHTTPRequest(url: url, form: form, cookie: jar.header(for: url), referer: referer),
                       authenticating: authenticating)
    }

    func request(_ url: URL, fields: [SchoolFormField]?, referer: URL? = nil) async throws -> SchoolHTTPResponse {
        try await send(SchoolHTTPRequest(url: url, fields: fields, cookie: jar.header(for: url), referer: referer),
                       authenticating: false)
    }

    func confirmCookies() { confirmedJar = jar }

    private func send(_ request: SchoolHTTPRequest, authenticating: Bool) async throws -> SchoolHTTPResponse {
        let url = request.url
        lastStatus = nil
        try Task.checkCancellation()
        guard SchoolEndpoints.allowed(url) else { throw SchoolSyncError.at(.trust) }
        let response: SchoolHTTPResponse
        do {
            response = try await client.transport.send(request)
        } catch SchoolSyncError.unsupportedPortalResponse {
            throw SchoolSyncError.at(.trust)
        }
        try Task.checkCancellation()
        SchoolSyncTrace.current?.received(response.status)
        switch response.status {
        case 200, 301, 302, 303, 307, 308:
            do { try jar.receive(response, at: url) } catch { throw SchoolSyncError.at(.trust, .sanitized(error)) }
            lastStatus = response.status
            if response.header("Set-Cookie") != nil { await diagnostics?.record(in: jar) }
            return response
        case 401, 403:
            if url == SchoolEndpoints.probe { await diagnostics?.record(.probeRejected, in: jar) }
            throw authenticating ? SchoolSyncError.invalidCredentials : SchoolSyncError.sessionExpired
        case 429: throw SchoolSyncError.rateLimited
        case 408, 500...599:
            lastStatus = response.status
            throw SchoolSyncError.at(response.status == 503 ? .maintenance : .status, .networkFailure)
        default:
            lastStatus = response.status
            throw SchoolSyncError.at(.status)
        }
    }

    func login(username: String?, password: String?, preferPasskey: Bool) async throws {
        defer { diagnostics = nil }
        bootstrap = Bootstrap(expectedAccount: username?.trimmed)
        do {
            try await authenticate(username: username, password: password, preferPasskey: preferPasskey)
            try await validateAcademicSession()
            if !jar.hasSession(for: SchoolEndpoints.login) { bootstrap = nil }
        } catch SchoolSyncError.sessionExpired {
            try await renewAcademicSession()
        }
        await diagnostics?.record(.verified, in: jar)
    }

    func read(_ query: SchoolQuery, onRenewal: @Sendable (SchoolCookieJar) async throws -> Void) async throws -> SchoolResult {
        defer { bootstrap = nil }
        do {
            return try await fetch(query)
        } catch SchoolSyncError.sessionExpired {
            do {
                try await renewAcademicSession()
            } catch SchoolSyncError.challengeRequired, SchoolSyncError.invalidCredentials {
                // A new human ceremony or a different account requires a new scope.
                throw SchoolSyncError.sessionExpired
            }
            // A later data error must not leave only the expired session on disk.
            try await onRenewal(jar)
            // Rediscover forms and CSRF fields. Do not replay the failed request.
            return try await fetch(query)
        }
    }

    private func renewAcademicSession() async throws {
        try Task.checkCancellation()
        guard let context = bootstrap else { throw SchoolSyncError.sessionExpired }
        bootstrap = nil
        // A rejected callback, failed probe or mismatched account must never install
        // its cookies in the live connection, even when the failure is transient.
        let candidate = SchoolConnection(client: client, jar: try jar.forCASExchange(), diagnostics: diagnostics)
        await diagnostics?.record(.casExchange, in: jar)
        let validated = try await candidate.exchange(context)
        try Task.checkCancellation()
        jar = validated
        // The exchange has just opened the academic probe with exactly these cookies.
        confirmCookies()
    }

    private func exchange(_ context: Bootstrap) async throws -> SchoolCookieJar {
        bootstrap = context
        let login = SchoolEndpoints.login
        try await finish(try await request(login), at: login, canPrompt: false)
        try await validateAcademicSession()
        return jar
    }

    private func validateAcademicSession() async throws {
        try await probe()
        if let expected = bootstrap?.expectedAccount {
            try await confirmAccount(expected)
        }
    }

    private func authenticate(username: String?, password: String?, preferPasskey: Bool) async throws {
        let login = SchoolEndpoints.login
        try Task.checkCancellation()
        if preferPasskey {
            let assertion = try await client.passkeys.assertion(for: login)
            try Task.checkCancellation()
            switch assertion {
            case .unavailable: break
            case .interactiveWeb:
                try await verify(.interactiveWeb(url: login), at: login)
                return
            case .authenticated(let cookies):
                try jar.merge(cookies)
                return
            }
        }
        guard let username, let password else {
            try await verify(.interactiveWeb(url: login), at: login)
            return
        }
        guard !username.trimmed.isEmpty, !password.isEmpty else { throw SchoolSyncError.invalidCredentials }
        let initial = try await request(login, authenticating: true)
        if initial.status != 200 {
            try await finish(initial, at: login)
            return
        }
        let source = try initial.text()
        let page = try PortalHTML.parse(source)
        if page.isMaintenancePage { throw SchoolSyncError.serviceUnavailable }
        if let challenge = Self.challenge(page, at: login) {
            try await verify(challenge, at: login)
            return
        }
        guard let encryption = client.encryption,
              page.descendants("form").contains(where: { $0["id"] == "pwdFromId" }) else {
            try await verify(.interactiveWeb(url: login), at: login)
            return
        }
        let form = try PortalForm(document: page, id: "pwdFromId", page: login, destination: login)
        let salts = form.element.descendants("input").filter { $0["id"] == "pwdEncryptSalt" }
        guard salts.count == 1, let salt = salts.first?["value"]?.trimmed, [16, 24, 32].contains(salt.utf8.count),
              form.fields["execution"]?.isEmpty == false, form.fields["_eventId"] == "submit" else {
            throw SchoolSyncError.unsupportedPortalResponse
        }
        var fields = form.fields
        fields["passwordText"] = nil
        fields["username"] = username.trimmed
        fields["password"] = try Self.encodedPassword(password, salt: salt, encryption: encryption)
        fields["captcha"] = ""
        let submitted = try await request(login, form: fields, referer: login, authenticating: true)
        try await finish(submitted, at: login)
    }

    private static func encodedPassword(_ password: String, salt: String,
                                        encryption: any CASPasswordEncrypting) throws -> String {
        func randomASCII(count: Int) -> Data {
            let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789".utf8)
            var generator = SystemRandomNumberGenerator()
            return Data((0..<count).map { _ in alphabet.randomElement(using: &generator)! })
        }
        let plaintext = randomASCII(count: 64) + Data(password.utf8)
        let ciphertext = try encryption.encrypt(plaintext, key: Data(salt.utf8), iv: randomASCII(count: 16))
        guard ciphertext.count == (plaintext.count / 16 + 1) * 16 else {
            throw SchoolSyncError.unsupportedPortalResponse
        }
        return ciphertext.base64EncodedString()
    }

    private static func challenge(_ page: PortalHTML, at url: URL) -> LoginChallenge? {
        let elements = page.descendants()
        let identifiers = elements.flatMap { [$0["id"], $0["name"], $0["class"]] }.compactMap { $0 }
            .joined(separator: " ").lowercased()
        let text = page.text.lowercased()
        if url.path.contains("/reAuthCheck/") || identifiers.contains("smscode") || identifiers.contains("otpcode")
            || ["短信验证码", "二次验证", "双因子", "动态码", "two-factor"].contains(where: text.contains) {
            return .smsOrSecondFactor
        }
        if identifiers.contains("slider") || identifiers.contains("slidecaptcha")
            || text.contains("滑块") || text.contains("拼图验证") { return .slider }
        if identifiers.contains("captcha") || text.contains("验证码") || text.contains("captcha") {
            return .imageCaptcha
        }
        if text.contains("扫码验证") || text.contains("身份核验") { return .interactiveWeb(url: url) }
        return nil
    }

    private func verify(_ challenge: LoginChallenge, at url: URL) async throws {
        try Task.checkCancellation()
        guard SchoolEndpoints.allowed(url), url.host == SchoolEndpoints.authHost else {
            throw SchoolSyncError.unsupportedPortalResponse
        }
        let response = try await client.verification.handle(challenge, at: url, cookies: jar.cookies)
        try Task.checkCancellation()
        guard case .completed(let cookies, let tokens) = response else { throw SchoolSyncError.challengeCancelled }
        jar = try SchoolCookieJar.browserSnapshot(cookies)
        await diagnostics?.record(.browserComplete, in: jar)
        if !tokens.isEmpty {
            guard tokens.count == 1, let ticket = tokens["ticket"] else { throw SchoolSyncError.unsupportedPortalResponse }
            let callback = SchoolEndpoints.service.appending(queryItems: [URLQueryItem(name: "ticket", value: ticket)])
            try acceptTicket(callback)
            try await finish(try await request(callback), at: callback, canPrompt: false)
        } else if !jar.hasLoginCandidate {
            await diagnostics?.record(.noAcademicCookie, in: jar)
            throw SchoolSyncError.challengeRequired
        }
    }

    private func acceptTicket(_ callback: URL) throws {
        guard let ticket = SchoolEndpoints.callbackTicket(callback), ticket != bootstrap?.redeemedTicket else {
            throw SchoolSyncError.unsupportedPortalResponse
        }
        bootstrap?.redeemedTicket = ticket
    }

    private func finish(_ initial: SchoolHTTPResponse, at page: URL, canPrompt: Bool = true) async throws {
        var response = initial
        var current = page
        var visitedLegacyLogin = false
        for _ in 0..<10 {
            if response.status == 200 {
                if current.host == SchoolEndpoints.academicHost {
                    _ = try await checkedAcademicContent(response)
                    return
                }
                let document = try PortalHTML.parse(response.text())
                if document.isMaintenancePage { throw SchoolSyncError.serviceUnavailable }
                guard canPrompt else {
                    await diagnostics?.record(.casLogin200, in: jar)
                    throw SchoolSyncError.challengeRequired
                }
                let message = document.loginErrorText.lowercased()
                if message.range(of: #"(?:密码|用户名|账号|帐号).{0,12}(?:错误|不正确|不存在|有误|不匹配|过期)|invalid credentials|incorrect password|已锁定|已冻结"#,
                                 options: .regularExpression) != nil {
                    throw SchoolSyncError.invalidCredentials
                }
                let challenge = Self.challenge(document, at: current) ?? .interactiveWeb(url: current)
                try await verify(challenge, at: current)
                return
            }
            guard let location = response.header("Location"),
                  let next = SchoolEndpoints.redirect(location, from: current),
                  SchoolEndpoints.allowed(next) else { throw SchoolSyncError.unsupportedPortalResponse }
            if current.host == SchoolEndpoints.authHost {
                if next.host == SchoolEndpoints.academicHost {
                    try acceptTicket(next)
                } else if next.path.hasPrefix("/authserver/reAuthCheck/") {
                    guard canPrompt else { throw SchoolSyncError.challengeRequired }
                    try await verify(.smsOrSecondFactor, at: next)
                    return
                } else {
                    // WUST's legacy login forwards the same service to modern CAS.
                    // An exchange may cross that bridge once, never replay a form.
                    let legacy = next.path == SchoolEndpoints.legacyLoginPath
                    let bridge = legacy || current.path == SchoolEndpoints.legacyLoginPath
                    guard SchoolEndpoints.isCASLogin(next, requireService: bridge),
                          !legacy || !visitedLegacyLogin else { throw SchoolSyncError.unsupportedPortalResponse }
                    guard canPrompt || bridge else { throw SchoolSyncError.challengeRequired }
                    if legacy { visitedLegacyLogin = true }
                }
            } else if SchoolEndpoints.isLoginPage(next) {
                throw SchoolSyncError.sessionExpired
            } else if !SchoolEndpoints.isAcademicLanding(next) {
                throw SchoolSyncError.unsupportedPortalResponse
            }
            // Never replay a POST body across a redirect, including 307/308.
            current = next
            response = try await request(next, authenticating: next.host == SchoolEndpoints.authHost)
        }
        throw SchoolSyncError.unsupportedPortalResponse
    }
}
