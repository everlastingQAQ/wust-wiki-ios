import Foundation
import XCTest
@testable import SchoolSession

final class AuthTests: XCTestCase, @unchecked Sendable {
    private let callback = "https://bkjx.wust.edu.cn/jsxsd/?ticket=ST-synthetic"
    private let user = "202499990001"
    private let password = "SuperSecretPass!99"
    private var identity: SchoolHTTPResponse {
        .page("<table id='xjkpTable'><tr><td>学号：\(user)</td></tr></table>")
    }

    func testBzbCandidatesProbeDirectlyBeforeCAS() async throws {
        for name in ["bzb_jsxsd", "bzb_njw", "JSESSIONID", "SESSION"] {
            for path in ["/jsxsd", "/"] {
                let sessionID = SchoolCookie(name: name, value: "portal-demo", host: SchoolEndpoints.academicHost, path: path)
                let items = [PortalFixture.route, PortalFixture.source, sessionID, PortalFixture.server]
                let network = MockHTTPTransport([.page("")])
                let actor = session(network, verification: MockVerification(.completed(cookies: items)))
                let trace = SchoolLoginDiagnostics()
                try await actor.loginInteractively(diagnostics: trace)
                let requests = await network.requests
                XCTAssertEqual(requests.map(\.url), [SchoolEndpoints.probe])
                let header = try XCTUnwrap(requests.first?.headers["Cookie"])
                XCTAssertEqual(Set(header.components(separatedBy: "; ")), ["\(name)=portal-demo", "SERVERID=server-demo|1|2"])
                let details = await trace.summary()
                XCTAssertEqual(details.reasons, [.browserComplete, .verified])
                XCTAssertEqual(details.hostCount, 2)
            }
        }
    }

    func testRoutingHintsAndWrongScopeCannotAuthorize() async {
        let items = [
            PortalFixture.server, PortalFixture.route,
            SchoolCookie(name: "bzb_jsxsd", value: "demo", host: SchoolEndpoints.authHost),
            SchoolCookie(name: "bzb_njw", value: "demo", host: SchoolEndpoints.academicHost, path: "/other"),
            SchoolCookie(name: "bzb_jsxsd", value: "demo", host: SchoolEndpoints.academicHost, expires: .distantPast),
            SchoolCookie(name: "SOURCEID_TGC", value: "demo", host: SchoolEndpoints.academicHost),
            SchoolCookie(name: "bzb_jsxsd", value: "bad,value", host: SchoolEndpoints.academicHost)
        ]
        XCTAssertNil(SchoolAuthClient.verificationCookies(items))
        let network = MockHTTPTransport([])
        let actor = session(network, verification: MockVerification(.completed(cookies: items)))
        let trace = SchoolLoginDiagnostics()
        await expectFailure(.challengeRequired) { try await actor.loginInteractively(diagnostics: trace) }
        let requests = await network.requests
        XCTAssertTrue(requests.isEmpty)
        let details = await trace.summary(failure: .challengeRequired)
        XCTAssertEqual(details.reasons, [.browserComplete, .noAcademicCookie, .challengeRequired])
        XCTAssertEqual(details.cookieNames, [.route, .serverID])
    }

    func testLegacyScriptIsConfirmedExpiryWithoutCAS() async {
        let network = MockHTTPTransport([.page(PortalFixture.expired, cookie: PortalFixture.academicHeader)])
        let handoff = MockVerification(.completed(cookies: [PortalFixture.server, PortalFixture.academic]))
        let actor = session(network, verification: handoff)
        let trace = SchoolLoginDiagnostics()
        await expectFailure(.sessionExpired) { try await actor.loginInteractively(diagnostics: trace) }
        let details = await trace.summary(failure: .sessionExpired)
        XCTAssertEqual(details.reasons, [.browserComplete, .probeRedirect, .expired])
        XCTAssertEqual(details.cookieNames, [.academic, .serverID])
        XCTAssertEqual(details.hostCount, 1)
        let requests = await network.requests
        XCTAssertEqual(requests.map(\.url), [SchoolEndpoints.probe])
    }

    func testIncompleteBrowserTapRetainsOnlyBoundedEvidence() async {
        let trace = SchoolLoginDiagnostics()
        let preference = SchoolCookie(name: "rememberMe", value: "202499990001", host: SchoolEndpoints.authHost)
        for _ in 0..<3 { await trace.incompleteHandoff([preference, PortalFixture.server]) }
        let details = await trace.summary(failure: .challengeCancelled)
        XCTAssertEqual(details.reasons, [.noAcademicCookie, .cancelled])
        XCTAssertEqual(details.cookieNames, [.serverID])
        XCTAssertEqual(details.hostCount, 1)
    }

    func testExpiredBzbScriptRenewsThroughLegacyCASOnce() async throws {
        let network = MockHTTPTransport([
            .page(PortalFixture.expired, cookie: PortalFixture.academicHeader),
            .redirect(PortalFixture.legacy), .redirect(PortalFixture.modern), .redirect(callback),
            .page("", cookie: "bzb_jsxsd=fresh-demo; Path=/jsxsd; HttpOnly"), .page("")
        ])
        let store = InMemoryCredentialStore()
        let handler = MockVerification(.completed(cookies: PortalFixture.handoff))
        let actor = session(network, store: store, verification: handler)
        let trace = SchoolLoginDiagnostics()
        let scope = try await actor.loginInteractively(diagnostics: trace)
        let requests = await network.requests
        XCTAssertEqual(requests.map(\.url.absoluteString), [
            SchoolEndpoints.probe.absoluteString, SchoolEndpoints.login.absoluteString, PortalFixture.legacy,
            PortalFixture.modern, callback, SchoolEndpoints.probe.absoluteString
        ])
        XCTAssertTrue(requests.allSatisfy { $0.method == "GET" && $0.body == nil })
        XCTAssertEqual(requests.map { $0.headers["Cookie"] }, [
            "bzb_jsxsd=portal-demo; SERVERID=server-demo|1|2",
            "route=route-demo; SOURCEID_TGC=source-demo", "SOURCEID_TGC=source-demo",
            "route=route-demo; SOURCEID_TGC=source-demo", "SERVERID=server-demo|1|2",
            "bzb_jsxsd=fresh-demo; SERVERID=server-demo|1|2"
        ])
        let saved = String(decoding: try XCTUnwrap(store.load(for: scope)), as: UTF8.self)
        XCTAssertTrue(saved.contains("fresh-demo"))
        XCTAssertFalse(saved.contains("portal-demo"))
        XCTAssertFalse(saved.contains("ST-synthetic"))
        let details = await trace.summary()
        XCTAssertEqual(details.reasons, [.browserComplete, .probeRedirect, .casExchange, .verified])
        XCTAssertEqual(details.cookieNames, [.academic, .route, .serverID, .sourceTGC])
    }

    func testNativeLoginReceivesAcademicAndAuthStickyCookiesOnTheirOwnHosts() async throws {
        let network = MockHTTPTransport([
            .page(fixture("login"), cookie: PortalFixture.authHeader), .redirect(callback),
            .page("", cookie: PortalFixture.academicHeader), .page(""), identity
        ])
        let actor = session(network)
        try await actor.login(username: user, password: password)
        let requests = await network.requests
        let authCookies = try XCTUnwrap(requests[1].headers["Cookie"])
        XCTAssertEqual(Set(authCookies.components(separatedBy: "; ")), ["JSESSIONID=auth-demo", "route=route-demo"])
        XCTAssertNil(requests[2].headers["Cookie"])
        XCTAssertEqual(requests.suffix(2).map { $0.headers["Cookie"] },
                       Array(repeating: "bzb_jsxsd=portal-demo; SERVERID=server-demo|1|2", count: 2))
    }

    func testLegacyNavigationRequiresTrustedHostAndNativeBridgeRequiresExactService() async throws {
        for address in [PortalFixture.legacy, PortalFixture.modern, "https://auth.wust.edu.cn/lyuapServer/continue"] {
            let url = try XCTUnwrap(URL(string: address))
            XCTAssertTrue(SchoolAuthClient.allowsVerificationNavigation(to: url))
            XCTAssertFalse(SchoolAuthClient.canFinishVerification(at: url))
        }
        for address in [
            "http://auth.wust.edu.cn/lyuapServer/login", "https://auth.wust.edu.cn.example.invalid/lyuapServer/login",
            "https://other@auth.wust.edu.cn/lyuapServer/login", "https://auth.wust.edu.cn:444/lyuapServer/login",
            "https://auth.wust.edu.cn/lyuapServer/./login", "https://auth.wust.edu.cn/lyuapServer/../authserver/login",
            "https://auth.wust.edu.cn/lyuapServer/%2E%2E/authserver/login", "https://auth.wust.edu.cn/lyuapServer2/login"
        ] {
            XCTAssertFalse(SchoolAuthClient.allowsVerificationNavigation(to: try XCTUnwrap(URL(string: address))))
        }
        for target in ["/lyuapServer/other", "/lyuapServer/login?service=other", "/lyuapServer/../authserver/login",
                       PortalFixture.legacy + "&service=other", PortalFixture.legacy + "&ticket=ST-other"] {
            let network = MockHTTPTransport([.redirect(target)])
            let actor = session(network)
            await expectFailure(.unsupportedPortalResponse) { try await actor.login(username: user, password: password) }
            let requests = await network.requests
            XCTAssertEqual(requests.count, 1)
        }
        let loop = MockHTTPTransport([.redirect(PortalFixture.legacy), .redirect(PortalFixture.modern), .redirect(PortalFixture.legacy)])
        let actor = session(loop, verification: MockVerification(.completed(cookies: [PortalFixture.source])))
        await expectFailure(.unsupportedPortalResponse) { try await actor.loginInteractively() }
        let requests = await loop.requests
        XCTAssertEqual(requests.count, 3)
    }

    func testDirectLoginUsesCASFieldsAndAnIsolatedCookieJar() async throws {
        let store = InMemoryCredentialStore()
        let network = MockHTTPTransport([
            .page(fixture("login"), cookie: "CAS=session-one; Path=/authserver; Secure; HttpOnly"),
            .redirect(callback, cookie: "CAS=session-two; Path=/authserver; Secure"),
            .redirect("/jsxsd/framework/main.jsp", cookie: "JSESSIONID=academic; Path=/jsxsd/; Secure"),
            .page("<title>教务系统</title>"), .page(""), identity
        ])
        let actor = session(network, store: store)
        let scope = try await actor.login(username: user, password: password)
        let state = await actor.state
        XCTAssertEqual(state, .authenticated(scope))
        let requests = await network.requests
        XCTAssertEqual(requests.map(\.method), ["GET", "POST", "GET", "GET", "GET", "GET"])
        XCTAssertEqual(requests.last?.url, SchoolEndpoints.identity)
        XCTAssertEqual(requests.first?.url.host, "auth.wust.edu.cn")
        XCTAssertEqual(URLComponents(url: requests[0].url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value,
                       "https://bkjx.wust.edu.cn/jsxsd/")
        let body = String(decoding: try XCTUnwrap(requests[1].body), as: UTF8.self)
        XCTAssertTrue(body.contains("execution=example%2Bflow%3D1"))
        XCTAssertTrue(body.contains("_eventId=submit"))
        XCTAssertTrue(body.contains("_csrf=one%26two"))
        XCTAssertTrue(body.contains("password=%2F"))
        XCTAssertFalse(body.contains("passwordText"))
        XCTAssertFalse(body.contains("SuperSecret"))
        XCTAssertEqual(requests[1].headers["Origin"], "https://auth.wust.edu.cn")
        XCTAssertEqual(requests[1].headers["Cookie"], "CAS=session-one")
        XCTAssertNil(requests[2].headers["Cookie"])
        XCTAssertNil(requests[2].body)
        XCTAssertEqual(requests[3].headers["Cookie"], "JSESSIONID=academic")
        XCTAssertEqual(requests[4].url, SchoolEndpoints.probe)
        let saved = String(decoding: try XCTUnwrap(store.load(for: scope)), as: UTF8.self)
        for secret in [user, password, "ST-synthetic", "execution", "username"] {
            XCTAssertFalse(saved.contains(secret))
            XCTAssertFalse(scope.displayLabel.contains(secret))
        }
        XCTAssertTrue(saved.contains("session-two"))
        XCTAssertFalse(saved.contains("session-one"))
    }

    func testOnlySessionIdentifiersSurviveBrowserLoginAndRestore() async throws {
        let unrelated = [
            SchoolCookie(name: "rememberUser", value: user, host: "auth.wust.edu.cn"),
            SchoolCookie(name: "preference", value: "demo-preference", host: "bkjx.wust.edu.cn")
        ]
        let handler = MockVerification(.completed(cookies: unrelated + [schoolCookie()]))
        let store = InMemoryCredentialStore()
        let actor = session(MockHTTPTransport([.page("")]), store: store, verification: handler)
        let scope = try await actor.loginInteractively()
        let encoded = String(decoding: try XCTUnwrap(store.load(for: scope)), as: UTF8.self)
        for cookie in unrelated {
            XCTAssertFalse(encoded.contains(cookie.name))
            XCTAssertFalse(encoded.contains(cookie.value))
        }
        let network = MockHTTPTransport([.page(fixture("grade-query")), .page(fixture("grades"))])
        let restored = session(network, store: store)
        try await restored.restore(scope)
        _ = try await restored.fetchGrades(scope: scope)
        let requests = await network.requests
        XCTAssertEqual(requests.first?.headers["Cookie"], "JSESSIONID=FAKE_SECRET_COOKIE_12345")
    }

    func testBrowserImportIgnoresInvalidPreference() async throws {
        let host = SchoolEndpoints.academicHost
        let invalid = [
            SchoolCookie(name: "pref+v", value: "prefs", host: host),
            SchoolCookie(name: "pref", value: "one,two", host: host),
            SchoolCookie(name: "SESSION", value: "a", host: "wust.edu.cn"),
            SchoolCookie(name: "SESSION", value: "b", host: host, path: "relative"),
            SchoolCookie(name: "SESSION", value: "c", host: host, path: "/jsxsd\n"),
            SchoolCookie(name: "SESSION", value: "d", host: host, expires: .distantPast),
            schoolCookie("a\r\nInvalid: yes"), schoolCookie("bad;value"), schoolCookie("非 ASCII")
        ]
        let route = SchoolCookie(name: "route", value: "server", host: host)
        let network = MockHTTPTransport([.page("")])
        let store = InMemoryCredentialStore()
        let handler = MockVerification(.completed(cookies: [schoolCookie("valid"), route] + invalid))
        let actor = session(network, store: store, verification: handler)
        let scope = try await actor.loginInteractively()
        let requests = await network.requests
        XCTAssertEqual(requests.map { $0.headers["Cookie"] }, ["JSESSIONID=valid"])
        let saved = String(decoding: try XCTUnwrap(store.load(for: scope)), as: UTF8.self)
        XCTAssertFalse(saved.contains("route"))
        for items in [[], invalid, [route], [SchoolCookie(name: "JSESSIONID", value: "x", host: host, path: "/jsxsd2")]] {
            XCTAssertNil(SchoolAuthClient.verificationCookies(items))
            let unused = MockHTTPTransport([])
            let rejected = session(unused, verification: MockVerification(.completed(cookies: items)))
            await expectFailure(.challengeRequired) { try await rejected.loginInteractively() }
            let sent = await unused.requests
            XCTAssertTrue(sent.isEmpty)
        }
    }

    func testAcademicProbeCanRenewOnce() async throws {
        let landing = SchoolHTTPResponse.page("", cookie: "JSESSIONID=fresh; Path=/jsxsd; Secure; HttpOnly")
        let cas = casCookie()
        let casOnly = MockHTTPTransport([.redirect(callback), landing, .page("")])
        let web = session(casOnly, verification: MockVerification(.completed(cookies: [cas])))
        try await web.loginInteractively()
        let webRequests = await casOnly.requests
        XCTAssertEqual(webRequests.map(\.url.absoluteString), [SchoolEndpoints.login.absoluteString, callback,
                                                            SchoolEndpoints.probe.absoluteString])

        let network = MockHTTPTransport([
            .page("<div id=slider></div>"), .redirect("/jsxsd/sso.jsp"),
            .redirect(callback), landing, .page(""), identity, .init(status: 401)
        ])
        let store = InMemoryCredentialStore()
        let handler = MockVerification(.completed(cookies: [schoolCookie("stale"), cas]))
        let actor = session(network, store: store, verification: handler)
        let scope = try await actor.login(username: user, password: password)
        let saved = String(decoding: try XCTUnwrap(store.load(for: scope)), as: UTF8.self)
        XCTAssertTrue(saved.contains("fresh"))
        for value in ["stale", user, password, "ST-synthetic"] { XCTAssertFalse(saved.contains(value)) }
        await expectFailure(.sessionExpired) { _ = try await actor.fetchTerms(scope: scope) }
        let requests = await network.requests
        XCTAssertEqual(requests.map(\.url), [SchoolEndpoints.login, SchoolEndpoints.probe, SchoolEndpoints.login,
                                             try XCTUnwrap(URL(string: callback)), SchoolEndpoints.probe,
                                             SchoolEndpoints.identity, SchoolEndpoints.timetable])
        XCTAssertEqual(requests.map { $0.headers["Cookie"] }, [nil, "JSESSIONID=stale", "CASTGC=synthetic-cas", nil,
                                                               "JSESSIONID=fresh", "JSESSIONID=fresh", "JSESSIONID=fresh"])
        XCTAssertTrue(requests.allSatisfy { $0.method == "GET" && $0.body == nil })
        XCTAssertNil(store.load(for: scope))
    }

    func testRenewalStopsOnRepeatedExpiryChallengeAndInvalidCallback() async {
        let landing = SchoolHTTPResponse.page("", cookie: "JSESSIONID=fresh; Path=/jsxsd")
        let cases: [([SchoolHTTPResponse], SchoolSyncError)] = [
            ([.redirect(callback), landing, .init(status: 403)], .sessionExpired),
            ([.page(fixture("login"))], .challengeRequired),
            ([.redirect("/authserver/reAuthCheck/reAuthLoginView.do")], .challengeRequired),
            ([.redirect("https://example.invalid/")], .unsupportedPortalResponse),
            ([.redirect("/authserver/other")], .unsupportedPortalResponse),
            ([.redirect(callback + "&ticket=ST-extra")], .unsupportedPortalResponse),
            ([.redirect(callback + "&service=other")], .unsupportedPortalResponse),
            ([.redirect(callback.replacingOccurrences(of: "ST-", with: "bad-"))], .unsupportedPortalResponse),
            ([.redirect(callback), .redirect("/jsxsd/otherAction.do")], .unsupportedPortalResponse),
            ([.redirect(callback), .page("<title>服务暂不可用</title>")], .serviceUnavailable),
            ([.redirect(callback), .redirect(callback)], .unsupportedPortalResponse)
        ]
        for (responses, error) in cases {
            let human = MockVerification(.completed(cookies: [casCookie(), schoolCookie()]))
            let network = MockHTTPTransport([.init(status: 401)] + responses)
            let actor = session(network, verification: human)
            await expectFailure(error) { try await actor.loginInteractively() }
            let challenges = await human.challenges
            let requests = await network.requests
            XCTAssertEqual(challenges.count, 1)
            XCTAssertEqual(requests.count, responses.count + 1)
            XCTAssertTrue(requests.allSatisfy { $0.method == "GET" })
        }
    }

    func testRenewalRejectsConsumedTicketAndNeverRepostsPassword() async throws {
        for fresh in [false, true] {
            let retry = fresh ? callback + "-new" : callback
            let network = MockHTTPTransport([
                .page(fixture("login")), .redirect(callback, cookie: "CASTGC=issued; Path=/authserver"),
                .page("", cookie: "JSESSIONID=old; Path=/jsxsd"), .init(status: 401), .redirect(retry),
                .page("", cookie: "JSESSIONID=new; Path=/jsxsd"), .page(""), identity
            ])
            let actor = session(network)
            if fresh {
                try await actor.login(username: user, password: password)
            } else {
                await expectFailure(.unsupportedPortalResponse) { try await actor.login(username: user, password: password) }
            }
            let requests = await network.requests
            XCTAssertEqual(requests.count, fresh ? 8 : 5)
            XCTAssertEqual(requests.filter { $0.method == "POST" }.count, 1)
            XCTAssertEqual(requests.filter { $0.url.absoluteString == callback }.count, 1)
        }
    }

    func testAcademicProbeDistinguishesUnavailableFromExpired() async {
        let cases: [(SchoolHTTPResponse, SchoolSyncError)] = [
            (.page("<h1>教务系统维护中</h1>"), .serviceUnavailable), (.init(status: 429), .rateLimited),
            (.init(status: 408), .networkFailure), (.init(status: 503), .networkFailure),
            (.page("<title>教务系统</title><frameset></frameset>"), .unsupportedPortalResponse),
            (.redirect("/jsxsd/framework/xsMain_new.jsp"), .unsupportedPortalResponse)
        ]
        for (response, error) in cases {
            let network = MockHTTPTransport([response])
            let actor = session(network, verification: MockVerification(.completed(cookies: [casCookie(), schoolCookie()])))
            await expectFailure(error) { try await actor.loginInteractively() }
            let requests = await network.requests
            XCTAssertEqual(requests.map(\.url), [SchoolEndpoints.probe])
        }
    }

    func testPreferencesCannotMaskDeletionOfAcademicSession() async throws {
        let network = MockHTTPTransport([
            .page("", cookie: "preference=demo; Path=/jsxsd"),
            .page(fixture("grade-query"), cookie: "JSESSIONID=gone; Path=/jsxsd; Max-Age=0")
        ])
        let store = InMemoryCredentialStore()
        let actor = session(network, store: store)
        let scope = try await actor.loginInteractively()
        await expectFailure(.sessionExpired) { _ = try await actor.fetchGrades(scope: scope) }
        XCTAssertNil(store.load(for: scope))
        let requests = await network.requests
        XCTAssertEqual(requests.count, 2)
    }

    func testCredentialsRejectedOnceWithoutAutomaticRetry() async {
        let network = MockHTTPTransport([.page(fixture("login")), .page("<div id=msg>用户名或密码错误</div>")])
        let actor = session(network)
        await expectFailure(.invalidCredentials) { try await actor.login(username: user, password: password) }
        let requests = await network.requests
        let state = await actor.state
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(state, .signedOut)
    }

    func testHumanChallengeCannotSubstituteAnotherTypedAccount() async {
        let mismatch = "<table id='xjkpTable'><tr><td>学号：different-synthetic-account</td></tr></table>"
        let network = MockHTTPTransport([.page("<div id=slider></div>"), .page(""), .page(mismatch)])
        let actor = session(network)
        await expectFailure(.invalidCredentials) { try await actor.login(username: user, password: password) }
        let state = await actor.state
        XCTAssertEqual(state, .signedOut)
    }

    func testChallengeTypesHandOffToHumanBeforePasswordSubmission() async throws {
        let cases: [(String, LoginChallenge)] = [
            ("<div id='slider'>滑块</div>", .slider), ("<img id=captchaImg>", .imageCaptcha),
            ("<input name='smsCode'>短信验证码", .smsOrSecondFactor),
            ("<div>扫码验证</div>", .interactiveWeb(url: SchoolEndpoints.login))
        ]
        for (html, challenge) in cases {
            let human = MockVerification()
            let network = MockHTTPTransport([.page(fixture("login") + html, cookie: "CAS=a; Path=/"), .page(""), identity])
            let actor = session(network, verification: human)
            try await actor.login(username: user, password: password)
            let challenges = await human.challenges
            let cookies = await human.received
            let requests = await network.requests
            XCTAssertEqual(challenges, [challenge])
            XCTAssertEqual(cookies.first?.name, "CAS")
            XCTAssertEqual(requests.map(\.method), ["GET", "GET", "GET"])
            XCTAssertEqual(requests.last?.headers["Cookie"], "JSESSIONID=FAKE_SECRET_COOKIE_12345")
        }
    }

    func testChallengeCancelledOrMissingHandler() async {
        for (handler, failure) in [
            (MockVerification(.cancelled) as any VerificationChallengeHandler, SchoolSyncError.challengeCancelled),
            (RequireHumanVerification(), .challengeRequired)
        ] {
            let network = MockHTTPTransport([.page("<div id=slider>请拖动滑块</div>")])
            let actor = session(network, verification: handler)
            await expectFailure(failure) { try await actor.login(username: user, password: password) }
            let requests = await network.requests
            XCTAssertEqual(requests.count, 1)
        }
    }

    func testSecondFactorRedirectAndServerIssuedTicket() async throws {
        let handler = MockVerification(.completed(cookies: [], tokens: ["ticket": "ST-example"]))
        let network = MockHTTPTransport([
            .page(fixture("login")), .redirect("/authserver/reAuthCheck/reAuthLoginView.do"),
            .page("", cookie: "JSESSIONID=after-otp; Path=/jsxsd"), .page(""), identity
        ])
        let actor = session(network, verification: handler)
        try await actor.login(username: user, password: password)
        let challenges = await handler.challenges
        let requests = await network.requests
        XCTAssertEqual(challenges, [.smsOrSecondFactor])
        XCTAssertEqual(requests[2].url.query, "ticket=ST-example")
        XCTAssertNil(requests[2].body)
    }

    func testPostLoginChallengeRequiresVisibleCompletion() async throws {
        let human = MockVerification()
        let network = MockHTTPTransport([.page(fixture("login")), .page("<p>验证码不正确</p>"), .page(""), identity])
        let actor = session(network, verification: human)
        try await actor.login(username: user, password: password)
        let challenges = await human.challenges
        XCTAssertEqual(challenges, [.imageCaptcha])
    }

    func testIncompleteWebVerificationCannotStartSession() async {
        let actor = session(MockHTTPTransport([.page("<html>登录</html>")]))
        await expectFailure(.sessionExpired) { try await actor.loginInteractively() }
        let empty = session(MockHTTPTransport([]), verification: MockVerification(.completed(cookies: [])))
        await expectFailure(.challengeRequired) { try await empty.loginInteractively() }
        let untrusted = MockVerification(.completed(cookies: [], tokens: ["ticket": "ST-example&service=other"]))
        let invalid = session(MockHTTPTransport([]), verification: untrusted)
        await expectFailure(.unsupportedPortalResponse) { try await invalid.loginInteractively() }
    }

    func testPasskeyUnavailableFallsBackAndCustomSessionRequiresProbe() async throws {
        let fallback = MockVerification()
        let actor = session(MockHTTPTransport([.page("")]), verification: fallback)
        try await actor.loginInteractively(preferPasskey: true)
        let challenges = await fallback.challenges
        XCTAssertEqual(challenges, [.interactiveWeb(url: SchoolEndpoints.login)])
        let provider = MockPasskeys(result: .authenticated(cookies: [schoolCookie()]))
        let invalid = session(MockHTTPTransport([.init(status: 403)]), passkeys: provider)
        await expectFailure(.sessionExpired) { try await invalid.loginInteractively(preferPasskey: true) }
        let network = MockHTTPTransport([.page("")])
        let valid = session(network, verification: RequireHumanVerification(), passkeys: provider)
        try await valid.loginInteractively(preferPasskey: true)
        let requests = await network.requests
        XCTAssertEqual(requests.map(\.url), [SchoolEndpoints.probe])
    }

    func testNoNativeCipherUsesVisibleWebWithoutPostingPassword() async throws {
        let network = MockHTTPTransport([.page(fixture("login")), .page(""), identity])
        let actor = SchoolSessionActor(client: SchoolAuthClient(transport: network, verification: MockVerification()))
        try await actor.login(username: user, password: password)
        let methods = await network.requests.map(\.method)
        XCTAssertEqual(methods, ["GET", "GET", "GET"])
    }

    func testRejectsUntrustedFormTargetsAndInvalidSalts() async {
        let page = fixture("login")
        for variant in [
            page.replacingOccurrences(of: "/authserver/login", with: "https://example.invalid/authserver/login"),
            page.replacingOccurrences(of: "/authserver/login", with: "/authserver/login?service=other"),
            page.replacingOccurrences(of: "0123456789abcdef", with: "bad"),
            page.replacingOccurrences(of: "execution", with: "missing")
        ] {
            let network = MockHTTPTransport([.page(variant)])
            let actor = session(network)
            await expectFailure(.unsupportedPortalResponse) { try await actor.login(username: user, password: password) }
            let requests = await network.requests
            XCTAssertEqual(requests.count, 1)
        }
    }

    func testCallbackAndCookieIsolationAcrossAllRedirectStatuses() async throws {
        for status in [301, 302, 303, 307, 308] {
            let network = MockHTTPTransport([
                .page(fixture("login"), cookie: "JSESSIONID=cas; Path=/authserver; Secure"),
                .redirect(callback, status: status),
                .redirect("/jsxsd/framework/main.jsp", status: status,
                          cookie: "JSESSIONID=root; Path=/; Secure, JSESSIONID=first; Path=/jsxsd; HttpOnly"),
                .page("", cookie: "JSESSIONID=second; Path=/jsxsd; Secure"),
                .page("", cookie: "JSESSIONID=removed; Path=/; Max-Age=0"), identity
            ])
            let actor = session(network)
            try await actor.login(username: user, password: password)
            let requests = await network.requests
            XCTAssertEqual(requests.map(\.method), ["GET", "POST", "GET", "GET", "GET", "GET"])
            XCTAssertEqual(requests.map { $0.headers["Cookie"] }, [nil, "JSESSIONID=cas", nil,
                "JSESSIONID=first; JSESSIONID=root", "JSESSIONID=second; JSESSIONID=root", "JSESSIONID=second"])
            XCTAssertTrue(requests.dropFirst(2).allSatisfy { $0.body == nil && $0.headers["Referer"] == nil })
            XCTAssertTrue(requests.allSatisfy {
                $0.headers["User-Agent"] == SchoolHTTPIdentity.userAgent && $0.headers["Accept-Language"] == "zh-CN,zh;q=0.9"
            })
        }
    }

    func testTypedAccountInlineTextAndMismatch() async throws {
        let row = "<tr><td></td></tr>"
        let prefix = "<table id='xjkpTable'>" + row + row + "<tr>" + String(repeating: "<td></td>", count: 4)
        let label = "<td><span>学号</span>：<span>2024</span><span>9999</span><b>0001</b></td>"
        let end = "</tr></table>"
        let profile = SchoolHTTPResponse.page(prefix + label + end)
        let direct = MockHTTPTransport([
            .page(fixture("login")), .redirect(callback), .page("", cookie: "JSESSIONID=issued; Path=/jsxsd"),
            .page(""), profile
        ])
        try await session(direct).login(username: user, password: password)
        let challenge = SchoolHTTPResponse.page("<div id=slider></div>")
        try await session(MockHTTPTransport([challenge, .page(""), profile])).login(username: user, password: password)
        let cases: [(String, SchoolSyncError)] = [
            (label + "<td>学号：another</td>", .unsupportedPortalResponse),
            (label + label, .unsupportedPortalResponse), ("<td>姓名：synthetic</td>", .unsupportedPortalResponse),
            ("<td>学号：202499990002</td>", .invalidCredentials),
            ("<td>学号：2024 99990001</td>", .invalidCredentials)
        ]
        for (cells, error) in cases {
            let actor = session(MockHTTPTransport([challenge, .page(""), .page(prefix + cells + end)]))
            await expectFailure(error) { try await actor.login(username: user, password: password) }
            let state = await actor.state
            XCTAssertEqual(state, .signedOut)
        }
    }

    func testRedirectAllowlistAndLoopLimit() async {
        for location in ["http://bkjx.wust.edu.cn/jsxsd/?ticket=ST-example", callback + "&next=bad",
                         callback + "&ticket=ST-other", "https://untrusted@auth.wust.edu.cn/authserver/login",
                         "https://auth.wust.edu.cn:8080/authserver/login", "https://other.invalid/",
                         "https://bkjx.wust.edu.cn/jsxsd/test?ticket=ST-bad",
                         "https://bkjx.wust.edu.cn/jsxsd?ticket=ST-example", "/authserver/login?service=other",
                         "/authserver/logout", "/unrelated"] {
            let network = MockHTTPTransport([.redirect(location)])
            let actor = session(network)
            await expectFailure(.unsupportedPortalResponse) { try await actor.login(username: user, password: password) }
            let requests = await network.requests
            XCTAssertEqual(requests.count, 1)
        }
        let loop = MockHTTPTransport { _, _ in .redirect("/authserver/login") }
        let actor = session(loop)
        await expectFailure(.unsupportedPortalResponse) { try await actor.login(username: user, password: password) }
        let requests = await loop.requests
        XCTAssertLessThanOrEqual(requests.count, 11)
    }

    func testInteractiveVerificationNavigationStaysOnExpectedHTTPSOrigins() throws {
        XCTAssertTrue(SchoolAuthClient.canFinishVerification(at: SchoolEndpoints.service.appendingPathComponent("framework/xsMain_new.jsp")))
        for url in [SchoolEndpoints.login, SchoolEndpoints.service.appendingPathComponent("sso.jsp"),
                    SchoolEndpoints.service.appendingPathComponent("login"), try XCTUnwrap(URL(string: callback))] {
            XCTAssertTrue(SchoolAuthClient.allowsVerificationNavigation(to: url))
            XCTAssertFalse(SchoolAuthClient.canFinishVerification(at: url))
        }
        for address in ["https://auth.wust.edu.cn/authserver/login#login",
                        "https://bkjx.wust.edu.cn/jsxsd/framework/main.jsp"] {
            XCTAssertTrue(SchoolAuthClient.allowsVerificationNavigation(to: try XCTUnwrap(URL(string: address))))
        }
        for address in ["http://auth.wust.edu.cn/authserver/login", "https://auth.wust.edu.cn.attacker.invalid/authserver/login",
                        "https://auth.wust.edu.cn:9999/authserver/login", "https://auth.wust.edu.cn/other",
                        "https://other@bkjx.wust.edu.cn/jsxsd/", "https://bkjx.wust.edu.cn/jsxsd/%2e%2e/",
                        "file:///local", "javascript:void(0)"] {
            XCTAssertFalse(SchoolAuthClient.allowsVerificationNavigation(to: try XCTUnwrap(URL(string: address))))
        }
    }

    func testStatusClassificationDuringLogin() async {
        let cases: [(Int, SchoolSyncError)] = [(401, .invalidCredentials), (403, .invalidCredentials),
                                                (429, .rateLimited), (500, .networkFailure), (503, .networkFailure),
                                                (404, .unsupportedPortalResponse)]
        for (status, error) in cases {
            let actor = session(MockHTTPTransport([.init(status: status)]))
            await expectFailure(error) { try await actor.login(username: user, password: password) }
        }
    }

    func testCookiePathHostExpiryRotationAndInjection() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        var jar = SchoolCookieJar()
        try jar.receive(.page("", cookie: "A=a; Path=/; Secure, B=b; Path=/jsxsd; Secure"),
                        at: SchoolEndpoints.service, now: date)
        XCTAssertEqual(jar.header(for: SchoolEndpoints.probe, now: date), "B=b; A=a")
        XCTAssertEqual(jar.header(for: URL(string: "https://bkjx.wust.edu.cn/jsxsd-other")!, now: date), "A=a")
        XCTAssertNil(jar.header(for: SchoolEndpoints.login, now: date))
        try jar.merge([SchoolCookie(name: "A", value: "new", host: "bkjx.wust.edu.cn",
                                    expires: date.addingTimeInterval(5))], now: date)
        XCTAssertEqual(jar.header(for: SchoolEndpoints.probe, now: date), "B=b; A=new")
        XCTAssertEqual(jar.header(for: SchoolEndpoints.probe, now: date.addingTimeInterval(5)), "B=b")
        try jar.receive(.page("", cookie: "B=b; Max-Age=0; Path=/jsxsd"), at: SchoolEndpoints.probe, now: date)
        XCTAssertEqual(jar.header(for: SchoolEndpoints.probe, now: date), "A=new")
        XCTAssertThrowsError(try jar.merge([schoolCookie("bad\r\nInjected:yes")]))
        XCTAssertThrowsError(try jar.merge([SchoolCookie(name: "A", value: "bad", host: "untrusted.invalid")]))
    }

    func testCombinedCookieHeadersPreserveExpiresAndConstrainParentDomain() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let fields = "JSESSIONID=app; Path=/jsxsd; Secure; HttpOnly; Expires=Wed, 09 Jun 2038 10:18:14 GMT, "
            + "route=local; Domain=.wust.edu.cn; Path=/; Secure, SESSION=bad; Domain=other.invalid; Path=/"
        var jar = SchoolCookieJar()
        try jar.receive(.page("", cookie: fields), at: SchoolEndpoints.service, now: date)
        XCTAssertEqual(jar.header(for: SchoolEndpoints.probe, now: date), "JSESSIONID=app; route=local")
        XCTAssertNil(jar.header(for: SchoolEndpoints.login, now: date))
        XCTAssertNotNil(jar.cookies.first { $0.name == "JSESSIONID" }?.expires)
        XCTAssertEqual(jar.header(for: SchoolEndpoints.probe, now: Date(timeIntervalSince1970: 2_200_000_000)),
                       "route=local")
    }
}
