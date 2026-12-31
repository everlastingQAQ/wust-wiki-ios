import Foundation
import WikiContract
import WikiCore
import XCTest
@testable import SchoolSession

private extension SchoolSessionActor {
    // Inherit the session actor's executor so the gate opens after the second
    // caller has entered fetchGrades and suspended on the shared operation.
    func joinThenRelease(_ gate: ResponseGate) async throws -> SchoolSyncedGrades {
        Task { await release(gate) }
        return try await fetchGrades()
    }

    func release(_ gate: ResponseGate) async { await gate.resume() }
}

final class SessionTests: XCTestCase, @unchecked Sendable {
    private let term = "2026-2027-1"
    private let callback = "https://bkjx.wust.edu.cn/jsxsd/?ticket=ST-renewal"

    private var verified: MockVerification {
        MockVerification(.completed(cookies: [casCookie(), schoolCookie("original")]))
    }

    func testBzbAndStickyCookiesSurviveRestoreWithStrictHostIsolation() async throws {
        struct Snapshot: Decodable { let cookies: [SchoolCookie] }
        for name in ["bzb_jsxsd", "bzb_njw"] {
            let academic = SchoolCookie(name: name, value: "academic-value", host: SchoolEndpoints.academicHost, path: "/jsxsd")
            let retained = [academic, PortalFixture.server, PortalFixture.route, PortalFixture.source, casCookie()]
            let ignored = [
                SchoolCookie(name: "rememberUser", value: "202499990001", host: SchoolEndpoints.academicHost),
                SchoolCookie(name: "route", value: "wrong-host", host: SchoolEndpoints.academicHost),
                SchoolCookie(name: "ticket", value: "ST-not-storable", host: SchoolEndpoints.authHost)
            ]
            let store = InMemoryCredentialStore()
            let handler = MockVerification(.completed(cookies: retained + ignored))
            let first = session(MockHTTPTransport([.page("")]), store: store, verification: handler)
            let scope = try await first.loginInteractively()
            let data = try XCTUnwrap(store.load(for: scope))
            let saved = try JSONDecoder().decode(Snapshot.self, from: data)
            XCTAssertEqual(saved.cookies, retained)
            let network = MockHTTPTransport([.page(fixture("timetable"), cookie: "SERVERID=rotated; path=/"), .page("")])
            let restored = session(network, store: store)
            try await restored.restore(scope)
            _ = try await restored.fetchTerms(scope: scope)
            let requests = await network.requests
            XCTAssertEqual(requests.map { $0.headers["Cookie"] }, [
                "\(name)=academic-value; SERVERID=server-demo|1|2", "\(name)=academic-value; SERVERID=rotated"
            ])
            let updated = try JSONDecoder().decode(Snapshot.self, from: XCTUnwrap(store.load(for: scope)))
            var jar = SchoolCookieJar()
            try jar.merge(updated.cookies)
            XCTAssertEqual(jar.header(for: SchoolEndpoints.login), "route=route-demo; CASTGC=synthetic-cas; SOURCEID_TGC=source-demo")
            XCTAssertEqual(jar.header(for: SchoolEndpoints.probe), "\(name)=academic-value; SERVERID=rotated")
        }
    }

    func testStickyCookiesCannotMaskMissingOrDeletedBzbSession() async throws {
        struct Snapshot: Encodable { let scope: SchoolAccountScope; let cookies: [SchoolCookie] }
        let scope = SchoolAccountScope(generation: 1)
        for items in [[PortalFixture.server, PortalFixture.route, PortalFixture.source],
                      [PortalFixture.academic, SchoolCookie(name: "SERVERID", value: "wrong", host: SchoolEndpoints.authHost)],
                      [PortalFixture.academic, SchoolCookie(name: "route", value: "x,bad", host: SchoolEndpoints.authHost)]] {
            let store = InMemoryCredentialStore()
            store.save(try JSONEncoder().encode(Snapshot(scope: scope, cookies: items)), for: scope)
            let actor = session(MockHTTPTransport([]), store: store)
            await expectFailure(.sessionExpired) { try await actor.restore(scope) }
            XCTAssertNil(store.load(for: scope))
        }
        for response in [SchoolHTTPResponse.page(fixture("timetable"), cookie: "bzb_jsxsd=gone; Max-Age=0; Path=/jsxsd"),
                         .page(PortalFixture.expired, cookie: PortalFixture.academicHeader)] {
            let store = InMemoryCredentialStore()
            let handler = MockVerification(.completed(cookies: [PortalFixture.academic, PortalFixture.server, PortalFixture.route]))
            let network = MockHTTPTransport([.page(""), response])
            let actor = session(network, store: store, verification: handler)
            let current = try await actor.loginInteractively()
            await expectFailure(.sessionExpired) { _ = try await actor.fetchTerms(scope: current) }
            let requests = await network.requests
            XCTAssertEqual(requests.map(\.url), [SchoolEndpoints.probe, SchoolEndpoints.timetable])
            XCTAssertNil(store.load(for: current))
        }
    }

    func testLegacyScriptTriggersFirstReadRecoveryWithoutFollowingItsServiceURL() async throws {
        let network = MockHTTPTransport([
            .page(""), .page(PortalFixture.expired), .redirect(callback),
            .page("", cookie: "bzb_jsxsd=recovered; Path=/jsxsd; HttpOnly"), .page(""),
            .page(fixture("timetable")), .page("")
        ])
        let handler = MockVerification(.completed(cookies: PortalFixture.handoff))
        let actor = session(network, verification: handler)
        let scope = try await actor.loginInteractively()
        let terms = try await actor.fetchTerms(scope: scope)
        XCTAssertEqual(terms.count, 2)
        let requests = await network.requests
        XCTAssertEqual(requests.map(\.url), [SchoolEndpoints.probe, SchoolEndpoints.timetable, SchoolEndpoints.login,
                                            try XCTUnwrap(URL(string: callback)), SchoolEndpoints.probe,
                                            SchoolEndpoints.timetable, SchoolEndpoints.calendar])
        XCTAssertTrue(requests.suffix(3).allSatisfy { $0.headers["Cookie"] == "bzb_jsxsd=recovered; SERVERID=server-demo|1|2" })
    }

    func testLoginDiagnosticReasonsDoNotExposeValuesOrAccountData() async throws {
        let trace = SchoolLoginDiagnostics()
        let student = "202499990001"
        let hidden = SchoolCookie(name: "id_\(student)", value: "secret-value", host: SchoolEndpoints.academicHost)
        let handler = MockVerification(.completed(cookies: PortalFixture.handoff + [hidden]))
        let network = MockHTTPTransport([
            .page("<div id=slider></div>"), .page(PortalFixture.expired),
            .page("<title>统一身份认证</title>", cookie: PortalFixture.authHeader)
        ])
        let actor = session(network, verification: handler)
        await expectFailure(.challengeRequired) {
            try await actor.login(username: student, password: "password-demo", diagnostics: trace)
        }
        let details = await trace.summary(failure: .challengeRequired)
        let ring = DiagnosticsRingBuffer()
        let entry = DiagnosticsEntry(timestamp: .distantPast, appVersion: "1.0", commitShort: "abcdef0", channel: .debug,
            osVersion: "17.0", action: .schoolLogin, outcome: .failure, durationMs: 0, schoolLogin: details)
        await ring.append(entry)
        let report = await ring.report(outcome: .failure)
        XCTAssertTrue(report.contains("reason=browserComplete|probeRedirect|casExchange|casLogin200|challengeRequired"))
        XCTAssertTrue(report.contains("hostCount=2 cookies=bzb_jsxsd,JSESSIONID,route,SERVERID,SOURCEID_TGC"))
        let encoded = String(decoding: try JSONEncoder().encode(entry), as: UTF8.self)
        for secret in PortalFixture.handoff.map(\.value) + [student, "auth-demo", "password-demo", "secret-value",
                "wust.edu.cn", "lyuapServer", "service=", "blankPage.jsp", "ST-", "id_"] {
            XCTAssertFalse(report.contains(secret))
            XCTAssertFalse(encoded.contains(secret))
        }
    }

    func testInertLoginMarkupKeepsCredentials() async throws {
        let snippets = [
            "<!-- <input type='password'> -->",
            "<script>function logout() { window.location.href='https://auth.wust.edu.cn/authserver/login'; }</script>",
            "<template><form><input type=password></form></template>",
            "<script type='text/template'>location.replace('/jsxsd/login')</script>"
        ]
        for snippet in snippets {
            let network = MockHTTPTransport([.page(""), .page(fixture("timetable") + snippet), .page("<p>假期</p>")])
            let store = InMemoryCredentialStore()
            let actor = session(network, store: store, verification: verified)
            let scope = try await actor.loginInteractively()
            let terms = try await actor.fetchTerms(scope: scope)
            let requests = await network.requests
            XCTAssertEqual(terms.count, 2)
            XCTAssertEqual(requests.map(\.url), [SchoolEndpoints.probe, SchoolEndpoints.timetable, SchoolEndpoints.calendar])
            XCTAssertNotNil(store.load(for: scope))
        }
    }

    func testReadRenewalRediscoversFormAndRechecksTypedAccount() async throws {
        let account = "<table id=xjkpTable><tr><td>学号：<span>test</span></td></tr></table>"
        let query = fixture("grade-query")
        for matches in [true, false] {
            let network = MockHTTPTransport([
                .page("<div id=slider></div>"), .page(""), .page(account),
                .page(query), .page("<form><input type=password></form>"), .redirect(callback),
                .page("", cookie: "JSESSIONID=renewed; Path=/jsxsd"), .page(""),
                .page(matches ? account : account.replacingOccurrences(of: "test", with: "different")),
                .page(query.replacingOccurrences(of: "synthetic", with: "new-field")), .page(fixture("grades"))
            ])
            let store = InMemoryCredentialStore()
            let actor = session(network, store: store, verification: verified)
            let scope = try await actor.login(username: "test", password: "sample")
            if matches {
                let result = try await actor.fetchGrades(scope: scope)
                XCTAssertEqual(result.entries.count, 5)
                let snapshot = String(decoding: try XCTUnwrap(store.load(for: scope)), as: UTF8.self)
                XCTAssertTrue(snapshot.contains("renewed"))
                XCTAssertFalse(snapshot.contains("original"))
                XCTAssertFalse(snapshot.contains("ST-renewal"))
            } else {
                await expectFailure(.sessionExpired) { _ = try await actor.fetchGrades(scope: scope) }
                XCTAssertNil(store.load(for: scope))
            }
            let requests = await network.requests
            XCTAssertEqual(requests.count, matches ? 11 : 9)
            XCTAssertEqual(requests[5].url, SchoolEndpoints.login)
            XCTAssertEqual(requests[5].headers["Cookie"], "CASTGC=synthetic-cas")
            XCTAssertNil(requests[6].headers["Cookie"])
            XCTAssertEqual(requests[7].url, SchoolEndpoints.probe)
            XCTAssertEqual(requests[8].url, SchoolEndpoints.identity)
            XCTAssertEqual(requests[8].headers["Cookie"], "JSESSIONID=renewed")
            if matches {
                XCTAssertEqual(requests.suffix(2).map(\.url), [SchoolEndpoints.gradeQuery, SchoolEndpoints.gradeList])
                let body = String(decoding: try XCTUnwrap(requests.last?.body), as: UTF8.self)
                XCTAssertTrue(body.hasPrefix("csrf=new-field&"))
            }
        }
    }

    func testReadRecoveryRespectsScopeAndStorage() async throws {
        for switchAccount in [true, false] {
            let gate = ResponseGate()
            let network = MockHTTPTransport { [callback] request, _ in
                if request.url == SchoolEndpoints.timetable { return .init(status: 401) }
                if request.url == SchoolEndpoints.login {
                    await gate.pause()
                    return .redirect(callback)
                }
                return .page("")
            }
            let store = InMemoryCredentialStore()
            let actor = session(network, store: store, verification: verified)
            let old = try await actor.loginInteractively()
            let pending = Task { try await actor.fetchTerms(scope: old) }
            await gate.waitForRequest()
            let expected: SchoolSessionState
            if switchAccount {
                let next = try await actor.loginInteractively()
                XCTAssertNotEqual(next, old)
                expected = .authenticated(next)
            } else {
                try await actor.logout()
                expected = .signedOut
            }
            await gate.resume()
            await expectFailure(.cancelled) { _ = try await pending.value }
            let requests = await network.requests
            let state = await actor.state
            XCTAssertFalse(requests.contains { $0.url.absoluteString == callback })
            XCTAssertEqual(state, expected)
            XCTAssertNil(store.load(for: old))
        }

        let locked = LockedCredentialStore()
        let network = MockHTTPTransport([
            .page(""), .init(status: 401), .redirect(callback),
            .page("", cookie: "JSESSIONID=renewed; Path=/jsxsd"), .page(""),
            .page(fixture("timetable")), .page("")
        ])
        let actor = SchoolSessionActor(client: SchoolAuthClient(transport: network, verification: verified), credentials: locked)
        let scope = try await actor.loginInteractively()
        let before = try locked.load(for: scope)
        locked.setLocked(true)
        await expectFailure(.storageFailure) { _ = try await actor.fetchTerms(scope: scope) }
        locked.setLocked(false)
        XCTAssertEqual(try locked.load(for: scope), before)
    }

    func testCancelledRecoveryCannotRedeemOrSave() async throws {
        let gate = ResponseGate()
        let network = MockHTTPTransport { [callback] request, _ in
            if request.url == SchoolEndpoints.timetable { return .init(status: 401) }
            if request.url == SchoolEndpoints.login {
                await gate.pause()
                return .redirect(callback)
            }
            return .page("")
        }
        let store = InMemoryCredentialStore()
        let actor = session(network, store: store, verification: verified)
        let scope = try await actor.loginInteractively()
        let saved = store.load(for: scope)
        let read = Task { try await actor.fetchTerms(scope: scope) }
        await gate.waitForRequest()
        read.cancel()
        await gate.resume()
        await expectFailure(.cancelled) { _ = try await read.value }
        let requests = await network.requests
        let state = await actor.state
        XCTAssertEqual(requests.map(\.url), [SchoolEndpoints.probe, SchoolEndpoints.timetable, SchoolEndpoints.login])
        XCTAssertEqual(state, .authenticated(scope))
        XCTAssertEqual(store.load(for: scope), saved)
    }

    func testConcurrentQueriesWaitForValidatedRenewal() async throws {
        let gate = ResponseGate()
        let network = MockHTTPTransport { [callback] request, index in
            switch request.url {
            case SchoolEndpoints.timetable where index == 1: return .redirect("/jsxsd/login")
            case SchoolEndpoints.login:
                await gate.pause()
                return .redirect(callback)
            case SchoolEndpoints.timetable: return .page(fixture("timetable"))
            case SchoolEndpoints.gradeQuery: return .page(fixture("grade-query"))
            case SchoolEndpoints.gradeList: return .page(fixture("grades"))
            default:
                return request.url.absoluteString == callback
                    ? .page("", cookie: "JSESSIONID=verified; Path=/jsxsd") : .page("")
            }
        }
        let actor = session(network, verification: verified)
        let scope = try await actor.loginInteractively()
        let read = Task { try await actor.fetchTerms(scope: scope) }
        await gate.waitForRequest()
        let grades = try await actor.joinThenRelease(gate)
        let terms = try await read.value
        XCTAssertEqual(grades.entries.count, 5)
        XCTAssertEqual(terms.count, 2)
        let requests = await network.requests
        XCTAssertEqual(requests.suffix(5).map(\.url), [SchoolEndpoints.probe, SchoolEndpoints.timetable,
                                                     SchoolEndpoints.calendar, SchoolEndpoints.gradeQuery,
                                                     SchoolEndpoints.gradeList])
        XCTAssertTrue(requests.suffix(5).allSatisfy { $0.headers["Cookie"] == "JSESSIONID=verified" })
    }

    func testTransientRenewalFailureDoesNotInstallCandidate() async throws {
        let store = InMemoryCredentialStore()
        let network = MockHTTPTransport([
            .page(""), .init(status: 401), .redirect(callback),
            .page("", cookie: "JSESSIONID=unverified; Path=/jsxsd"), .init(status: 503),
            .page(fixture("timetable")), .page("")
        ])
        let actor = session(network, store: store, verification: verified)
        let scope = try await actor.loginInteractively()
        let before = store.load(for: scope)
        await expectFailure(.networkFailure) { _ = try await actor.fetchTerms(scope: scope) }
        XCTAssertEqual(store.load(for: scope), before)
        _ = try await actor.fetchTerms(scope: scope)
        let requests = await network.requests
        XCTAssertEqual(requests.filter { $0.url == SchoolEndpoints.login }.count, 1)
        XCTAssertTrue(requests.suffix(2).allSatisfy { $0.headers["Cookie"] == "JSESSIONID=original" })
    }

    func testRenewedLoginSurvivesASeparateQueryParseError() async throws {
        let store = InMemoryCredentialStore()
        let network = MockHTTPTransport([
            .page(""), .init(status: 401), .redirect(callback),
            .page("", cookie: "JSESSIONID=verified; Path=/jsxsd"), .page(""), .page("<frameset></frameset>")
        ])
        let actor = session(network, store: store, verification: verified)
        let scope = try await actor.loginInteractively()
        await expectFailure(.parseFailure) { _ = try await actor.fetchTerms(scope: scope) }
        let next = MockHTTPTransport([.page(fixture("timetable")), .page("")])
        let restored = session(next, store: store)
        try await restored.restore(scope)
        _ = try await restored.fetchTerms(scope: scope)
        let requests = await next.requests
        XCTAssertEqual(requests.first?.headers["Cookie"], "JSESSIONID=verified")
    }

    func testReadRenewalIsBoundedAndDoesNotSurviveRestore() async throws {
        let store = InMemoryCredentialStore()
        let initial = session(MockHTTPTransport([.page("")]), store: store, verification: verified)
        let saved = try await initial.loginInteractively()
        let cold = MockHTTPTransport([.init(status: 401)])
        let restored = session(cold, store: store)
        try await restored.restore(saved)
        await expectFailure(.sessionExpired) { _ = try await restored.fetchTerms(scope: saved) }
        let coldRequests = await cold.requests
        XCTAssertEqual(coldRequests.map(\.url), [SchoolEndpoints.timetable])

        let network = MockHTTPTransport([
            .page(""), .redirect("/jsxsd/login"), .redirect(callback),
            .page("", cookie: "JSESSIONID=renewed; Path=/jsxsd"), .page(""),
            .page("<script>location.replace('/jsxsd/login')</script>")
        ])
        let actor = session(network, store: store, verification: verified)
        let scope = try await actor.loginInteractively()
        await expectFailure(.sessionExpired) { _ = try await actor.fetchTerms(scope: scope) }
        let requests = await network.requests
        XCTAssertEqual(requests.filter { $0.url == SchoolEndpoints.login }.count, 1)
        XCTAssertEqual(requests.filter { $0.url == SchoolEndpoints.timetable }.count, 2)
        XCTAssertNil(store.load(for: scope))
    }

    func testReadAvailabilityOrFormatErrorsDoNotEraseLogin() async throws {
        let cases: [(SchoolHTTPResponse, SchoolSyncError)] = [
            (.page("<title>系统维护中</title>"), .serviceUnavailable), (.init(status: 429), .rateLimited),
            (.init(status: 503), .networkFailure), (.redirect("/jsxsd/framework/xsMain_new.jsp"), .unsupportedPortalResponse),
            (.page("<frameset><frame src='/jsxsd/framework/main.jsp'></frameset>"), .parseFailure),
            (.init(body: Data([0xbd, 0xcc, 0xce, 0xf1])), .parseFailure)
        ]
        for (response, failure) in cases {
            let network = MockHTTPTransport([.page(""), response])
            let store = InMemoryCredentialStore()
            let actor = session(network, store: store, verification: verified)
            let scope = try await actor.loginInteractively()
            let snapshot = store.load(for: scope)
            await expectFailure(failure) { _ = try await actor.fetchTerms(scope: scope) }
            let state = await actor.state
            let requests = await network.requests
            XCTAssertEqual(state, .authenticated(scope))
            XCTAssertEqual(store.load(for: scope), snapshot)
            XCTAssertEqual(requests.count, 2)
        }
    }

    func testRestoreStillRejectsSingleMalformedCookieAlongsideValidSession() async throws {
        struct Snapshot: Encodable {
            let scope: SchoolAccountScope
            let cookies: [SchoolCookie]
        }
        let scope = SchoolAccountScope(generation: 1)
        for cookie in [SchoolCookie(name: "CASTGC", value: "bad,value", host: SchoolEndpoints.authHost),
                       SchoolCookie(name: "route", value: "server", host: SchoolEndpoints.academicHost)] {
            let store = InMemoryCredentialStore()
            let saved = Snapshot(scope: scope, cookies: [schoolCookie(), cookie])
            store.save(try JSONEncoder().encode(saved), for: scope)
            let actor = session(MockHTTPTransport([]), store: store)
            await expectFailure(.sessionExpired) { try await actor.restore(scope) }
            XCTAssertNil(store.load(for: scope))
        }
    }

    func testFailedCredentialRemovalRevokesImmediatelyAndRetriesBeforeNextLogin() async throws {
        let credentials = LockedCredentialStore()
        let network = MockHTTPTransport([.page(""), .page("")])
        let client = SchoolAuthClient(transport: network, verification: MockVerification())
        let actor = SchoolSessionActor(client: client, credentials: credentials)
        let old = try await actor.loginInteractively()
        credentials.setLocked(true)
        await expectFailure(.storageFailure) { try await actor.logout() }
        let state = await actor.state
        XCTAssertEqual(state, .signedOut)
        await expectFailure(.sessionExpired) { _ = try await actor.fetchGrades() }
        await expectFailure(.storageFailure) { try await actor.loginInteractively() }
        let requests = await network.requests
        XCTAssertEqual(requests.count, 1)
        credentials.setLocked(false)
        let next = try await actor.loginInteractively()
        XCTAssertNil(try credentials.load(for: old))
        XCTAssertNotNil(try credentials.load(for: next))
    }

    func testFailedCredentialSaveNeverPublishesSignedInState() async throws {
        let credentials = LockedCredentialStore()
        credentials.setLocked(true)
        let client = SchoolAuthClient(transport: MockHTTPTransport([.page("")]), verification: MockVerification())
        let actor = SchoolSessionActor(client: client, credentials: credentials)
        await expectFailure(.storageFailure) { try await actor.loginInteractively() }
        let state = await actor.state
        XCTAssertEqual(state, .signedOut)
    }

    func testDeferredColdRestoreCannotUndoLogout() async throws {
        let credentials = InMemoryCredentialStore()
        let first = session(MockHTTPTransport([.page("")]), store: credentials)
        let scope = try await first.loginInteractively()
        let relaunched = session(MockHTTPTransport([]), store: credentials)
        try await relaunched.logout()
        await expectFailure(.cancelled) { try await relaunched.restore(scope) }
        let state = await relaunched.state
        XCTAssertEqual(state, .signedOut)
    }

    func testInvalidCalendarIsNotTreatedAsAHoliday() async throws {
        let network = MockHTTPTransport([.page(""), .page(fixture("timetable")),
                                         .page("<li id=li_showWeek>第3周/20周 第4周/20周</li>")])
        let actor = session(network)
        try await actor.loginInteractively()
        let date = try XCTUnwrap(CampusCalendar.date("2026-09-07"))
        let trace = SchoolSyncTrace()
        let terms = try await actor.fetchTerms(on: date, trace: trace)
        XCTAssertTrue(terms.allSatisfy { $0.week1Monday == nil })
        XCTAssertEqual(trace.warning?.stage, .calendarParse)
        XCTAssertEqual(trace.warning?.reason, .invalidWeek)
        XCTAssertEqual(trace.warning?.presence(.weekLabel), .present)
    }

    func testAcademicRequestsAndCookieRotation() async throws {
        let grid = fixture("timetable")
        let network = MockHTTPTransport([
            .page(""), .page(grid, cookie: "JSESSIONID=rotated; Path=/jsxsd"),
            .page("<li id=li_showWeek>第2周/20周</li>"),
            .page(grid), .page(grid), .page(fixture("grade-query")), .page(fixture("grades"))
        ])
        let store = InMemoryCredentialStore()
        let actor = session(network, store: store)
        let scope = try await actor.loginInteractively()
        let day = try XCTUnwrap(CampusCalendar.date("2026-09-07"))
        let terms = try await actor.fetchTerms(on: day, scope: scope)
        XCTAssertEqual(terms.first(where: \.isCurrent)?.week1Monday, "2026-08-31")
        XCTAssertNil(terms.first(where: { !$0.isCurrent })?.week1Monday)
        let courses = try await actor.fetchTimetable(termId: term, scope: scope)
        let grades = try await actor.fetchGrades(scope: scope)
        XCTAssertEqual(courses.courses.count, 5)
        XCTAssertEqual(grades.entries.count, 5)
        let requests = await network.requests
        XCTAssertEqual(requests.map(\.url), [SchoolEndpoints.probe, SchoolEndpoints.timetable, SchoolEndpoints.calendar,
                                             SchoolEndpoints.timetable, SchoolEndpoints.timetable, SchoolEndpoints.gradeQuery,
                                             SchoolEndpoints.gradeList])
        XCTAssertEqual(requests[2].headers["Cookie"], "JSESSIONID=rotated")
        XCTAssertEqual(String(decoding: try XCTUnwrap(requests[2].body), as: UTF8.self), "rq=2026-09-07")
        XCTAssertEqual(String(decoding: try XCTUnwrap(requests[4].body), as: UTF8.self),
                       "csrf=synthetic%26value&xnxq01id=2026-2027-1&zc=&kbjcmsid=demo")
        XCTAssertEqual(String(decoding: try XCTUnwrap(requests[6].body), as: UTF8.self),
                       "csrf=synthetic&kcmc=&kcxz=&kksj=&sfxsbcxq=1&xsfs=all")
        let snapshot = String(decoding: try XCTUnwrap(store.load(for: scope)), as: UTF8.self)
        XCTAssertTrue(snapshot.contains("rotated"))
        XCTAssertFalse(snapshot.contains("FAKE_SECRET_COOKIE"))
        XCTAssertFalse(snapshot.contains(grades.entries[0].name))
        XCTAssertFalse(snapshot.contains(courses.courses[0].name))
    }

    func testCalendarBreakLeavesTermUnconfirmed() async throws {
        let actor = session(MockHTTPTransport([.page(""), .page(fixture("timetable")), .page("<p>假期</p>")]))
        try await actor.loginInteractively()
        let terms = try await actor.fetchTerms(on: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(terms.count, 2)
        XCTAssertTrue(terms.allSatisfy { $0.week1Monday == nil })
    }

    func testMismatchedOrIncompleteScheduleIsRejected() async throws {
        let grid = fixture("timetable")
        let malformed = grid.replacingOccurrences(of: "kbtable", with: "placeholder")
        let network = MockHTTPTransport([.page(""), .page(grid), .page(grid), .page(grid), .page(malformed)])
        let actor = session(network)
        try await actor.loginInteractively()
        await expectFailure(.unsupportedPortalResponse) { _ = try await actor.fetchTimetable(termId: "2026-2027-2") }
        await expectFailure(.parseFailure) { _ = try await actor.fetchTimetable(termId: term) }
    }

    func testGradeFormRejectsUnapprovedActionAndAbsentRetakeChoice() async throws {
        let page = fixture("grade-query")
        for input in [page.replacingOccurrences(of: "/jsxsd/kscj/cjcx_list", with: "https://other.invalid/"),
                      page.replacingOccurrences(of: "sfxsbcxq", with: "missing")] {
            let network = MockHTTPTransport([.page(""), .page(input)])
            let actor = session(network)
            try await actor.loginInteractively()
            await expectFailure(.unsupportedPortalResponse) { _ = try await actor.fetchGrades() }
            let requests = await network.requests
            XCTAssertEqual(requests.count, 2)
        }
    }

    func testExpiryViaRedirectLoginPageScriptOrHTTPStatusWipesCredentials() async throws {
        let errors: [SchoolHTTPResponse] = [
            .redirect("https://auth.wust.edu.cn/authserver/login"),
            .page("<title>统一身份认证</title>"),
            .page("<script>top.location.href='https://auth.wust.edu.cn/lyuapServer/login'</script>"),
            .page("<input type='password'>"), .init(status: 401), .init(status: 403)
        ]
        for response in errors {
            let store = InMemoryCredentialStore()
            let actor = session(MockHTTPTransport([.page(""), response]), store: store)
            let scope = try await actor.loginInteractively()
            await expectFailure(.sessionExpired) { _ = try await actor.fetchGrades() }
            let state = await actor.state
            XCTAssertEqual(state, .expired(scope))
            XCTAssertNil(store.load(for: scope))
            await expectFailure(.sessionExpired) { _ = try await actor.fetchGrades() }
        }
    }

    func testRateLimitingAndServerFailureKeepSessionForManualRetry() async throws {
        let network = MockHTTPTransport([.page(""), .init(status: 429), .init(status: 502),
                                         .page(fixture("grade-query")), .page(fixture("grades"))])
        let actor = session(network)
        let scope = try await actor.loginInteractively()
        await expectFailure(.rateLimited) { _ = try await actor.fetchGrades() }
        await expectFailure(.networkFailure) { _ = try await actor.fetchGrades() }
        let state = await actor.state
        XCTAssertEqual(state, .authenticated(scope))
        let result = try await actor.fetchGrades()
        XCTAssertEqual(result.entries.count, 5)
    }

    func testRestoreIsOfflineBoundToOriginalScopeAndRejectsCorruption() async throws {
        let store = InMemoryCredentialStore()
        let actor = session(MockHTTPTransport([.page("")]), store: store)
        let first = try await actor.loginInteractively()
        let network = MockHTTPTransport([])
        let restored = session(network, store: store)
        try await restored.restore(first)
        let state = await restored.state
        XCTAssertEqual(state, .authenticated(first))
        let requests = await network.requests
        XCTAssertTrue(requests.isEmpty)
        let second = SchoolAccountScope(id: first.id, generation: first.generation + 1)
        await expectFailure(.cancelled) { _ = try await restored.fetchGrades(scope: second) }
        store.save(try XCTUnwrap(store.load(for: first)), for: second)
        let wrongScope = session(network, store: store)
        await expectFailure(.sessionExpired) { try await wrongScope.restore(second) }
        XCTAssertNil(store.load(for: second))
        XCTAssertNotNil(store.load(for: first))
        store.save(Data("broken".utf8), for: first)
        let corrupt = session(network, store: store)
        await expectFailure(.sessionExpired) { try await corrupt.restore(first) }
        XCTAssertNil(store.load(for: first))
    }

    func testLateResponseAfterAccountChangeCannotUpdateNewSession() async throws {
        let gate = ResponseGate()
        let store = InMemoryCredentialStore()
        let network = MockHTTPTransport { request, _ in
            if request.url == SchoolEndpoints.gradeQuery { return .page(fixture("grade-query")) }
            if request.url == SchoolEndpoints.gradeList {
                await gate.pause()
                return .page(fixture("grades"), cookie: "JSESSIONID=old-result; Path=/jsxsd")
            }
            return .page("")
        }
        let actor = session(network, store: store)
        let first = try await actor.loginInteractively()
        let slow = Task { try await actor.fetchGrades(scope: first) }
        await gate.waitForRequest()
        let next = try await actor.loginInteractively()
        XCTAssertNotEqual(next.id, first.id)
        XCTAssertGreaterThan(next.generation, first.generation)
        await gate.resume()
        await expectFailure(.cancelled) { _ = try await slow.value }
        let state = await actor.state
        XCTAssertEqual(state, .authenticated(next))
        XCTAssertNil(store.load(for: first))
        let snapshot = String(decoding: try XCTUnwrap(store.load(for: next)), as: UTF8.self)
        XCTAssertFalse(snapshot.contains("old-result"))
        await expectFailure(.cancelled) { _ = try await actor.fetchGrades(scope: first) }
    }

    func testLateResponseAfterLogoutDiscardedEvenIfTransportIgnoresCancellation() async throws {
        let gate = ResponseGate()
        let network = MockHTTPTransport { request, _ in
            if request.url == SchoolEndpoints.timetable {
                await gate.pause()
                return .page(fixture("timetable"))
            }
            return .page("")
        }
        let store = InMemoryCredentialStore()
        let actor = session(network, store: store)
        let scope = try await actor.loginInteractively()
        let pending = Task { try await actor.fetchTerms(scope: scope) }
        await gate.waitForRequest()
        try await actor.logout()
        XCTAssertNil(store.load(for: scope))
        await gate.resume()
        await expectFailure(.cancelled) { _ = try await pending.value }
        let state = await actor.state
        XCTAssertEqual(state, .signedOut)
        XCTAssertNil(store.load(for: scope))
    }

    func testLogoutDuringLoginDoesNotResurrectTheSession() async throws {
        let gate = ResponseGate()
        let network = MockHTTPTransport { _, _ in
            await gate.pause()
            return .page("")
        }
        let actor = session(network)
        let login = Task { try await actor.loginInteractively() }
        await gate.waitForRequest()
        try await actor.logout()
        await gate.resume()
        await expectFailure(.cancelled) { _ = try await login.value }
        let state = await actor.state
        XCTAssertEqual(state, .signedOut)
    }

    func testConcurrentDuplicateRequestsShareOneFormAndOneResult() async throws {
        let gate = ResponseGate()
        let network = MockHTTPTransport { request, index in
            if request.url == SchoolEndpoints.gradeQuery {
                if index == 1 { await gate.pause() }
                return .page(fixture("grade-query"))
            }
            if request.url == SchoolEndpoints.gradeList { return .page(fixture("grades")) }
            return .page("")
        }
        let actor = session(network)
        try await actor.loginInteractively()
        let first = Task { try await actor.fetchGrades() }
        await gate.waitForRequest()
        let second = try await actor.joinThenRelease(gate)
        let firstResult = try await first.value
        XCTAssertEqual(firstResult, second)
        let requests = await network.requests
        XCTAssertEqual(requests.map(\.url), [SchoolEndpoints.probe, SchoolEndpoints.gradeQuery, SchoolEndpoints.gradeList])
    }

    func testRemoteLogoutCannotDelayLocalRevocation() async throws {
        let gate = ResponseGate()
        let auth = SchoolCookie(name: "CAS", value: "fake", host: "auth.wust.edu.cn", path: "/authserver")
        let handler = MockVerification(.completed(cookies: [auth, schoolCookie()]))
        let network = MockHTTPTransport { request, _ in
            if request.url == SchoolEndpoints.logout {
                await gate.pause()
                throw URLError(.timedOut)
            }
            return .page("")
        }
        let store = InMemoryCredentialStore()
        let actor = session(network, store: store, verification: handler)
        let scope = try await actor.loginInteractively()
        try await actor.logout()
        await gate.waitForRequest()
        let state = await actor.state
        let requests = await network.requests
        XCTAssertEqual(state, .signedOut)
        XCTAssertNil(store.load(for: scope))
        XCTAssertEqual(requests.last?.headers["Cookie"], "CAS=fake")
        await gate.resume()
    }

    func testRedactionOfCredentialAndGradeInputsAndUnderlyingErrors() async throws {
        let values = ["202499990001", "SuperSecretPass!99", "JSESSIONID=FAKE_SECRET_COOKIE_12345", "示例课程分数97.25"]
        let network = MockHTTPTransport { _, _ in
            throw NSError(domain: values.joined(), code: 7)
        }
        let actor = session(network)
        await expectFailure(.networkFailure) { try await actor.login(username: values[0], password: values[1]) }
        let ring = DiagnosticsRingBuffer()
        let actions: [DiagnosticsEntry.Action] = [.schoolLogin, .schoolRestore, .schoolTerms, .schoolSchedule,
                                                 .schoolGrades, .schoolLogout]
        for action in actions {
            for value in values {
                await ring.append(DiagnosticsEntry(timestamp: Date(timeIntervalSince1970: 0), appVersion: value,
                    commitShort: value, channel: .debug, osVersion: value, action: action, outcome: .failure,
                    durationMs: 30))
            }
        }
        let entries = await ring.entries()
        let encoded = String(decoding: try JSONEncoder().encode(entries), as: UTF8.self)
        let report = await ring.report()
        for value in values {
            XCTAssertFalse(encoded.contains(value))
            XCTAssertFalse(report.contains(value))
        }
        XCTAssertTrue(actions.allSatisfy { report.contains($0.rawValue) })
        XCTAssertFalse(String(describing: schoolCookie()).contains("FAKE_SECRET"))
    }
}
