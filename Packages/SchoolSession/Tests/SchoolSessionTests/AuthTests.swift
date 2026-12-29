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

    func testRedirectAllowlistAndLoopLimit() async {
        for location in ["http://bkjx.wust.edu.cn/jsxsd/?ticket=ST-example", callback + "&next=bad",
                         callback + "&ticket=ST-other", "https://untrusted@auth.wust.edu.cn/authserver/login",
                         "https://auth.wust.edu.cn:8080/authserver/login", "https://other.invalid/",
                         "https://bkjx.wust.edu.cn/jsxsd/test?ticket=ST-bad",
                         "https://bkjx.wust.edu.cn/jsxsd?ticket=ST-example", "/unrelated"] {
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
}
