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
        await expectFailure(.parseFailure) { _ = try await actor.fetchTerms(on: date) }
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
                       "csrf=synthetic%26value&kbjcmsid=demo&xnxq01id=2026-2027-1&zc=")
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
