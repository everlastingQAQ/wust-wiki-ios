import XCTest
import WebKit
import SchoolSession
import WikiCore
import WikiContract
@testable import WUSTWiki

private struct ExpiredPortalTransport: HTTPTransport {
    func send(_ request: SchoolHTTPRequest) async throws -> SchoolHTTPResponse {
        let html: String
        switch request.url.path {
        case "/jsxsd/framework/blankPage.jsp":
            html = "<script languge='javascript'>window.location.href='https://auth.wust.edu.cn/lyuapServer/login?service=https%3A%2F%2Fbkjx.wust.edu.cn%2Fjsxsd%2Fframework%2FblankPage.jsp'</script>"
        case "/authserver/login":
            html = "<title>统一身份认证</title>"
        default: throw SchoolSyncError.unsupportedPortalResponse
        }
        return SchoolHTTPResponse(body: Data(html.utf8))
    }
}

final class AppTests: XCTestCase {
    @MainActor
    private func schoolStore(_ folder: URL, credentials: any CredentialStore,
                             network: any HTTPTransport = AppSchoolTransport(),
                             verification: any VerificationChallengeHandler = AppSchoolVerification()) async throws -> AppStore {
        let client = SchoolAuthClient(transport: network, verification: verification)
        let session = SchoolSessionActor(client: client, credentials: credentials)
        let now = try XCTUnwrap(CampusCalendar.date("2026-09-07"))
        let store = AppStore(now: now, isUITest: true, persistence: LocalPersistence(directory: folder),
                             schoolSession: session)
        await store.loadLocalData()
        await store.restoreSchool()
        return store
    }

    @MainActor
    func testDoneWaitsForStableAcademicNavigation() throws {
        var page = VerificationPage()
        let host = "bkjx.wust.edu.cn"
        let landing = try XCTUnwrap(URL(string: "https://\(host)/jsxsd/framework/xsMain_new.jsp"))
        let cookie = SchoolCookie(name: "JSESSIONID", value: "synthetic", host: host, path: "/jsxsd")
        for address in [
            "https://auth.wust.edu.cn/authserver/login", "https://other.invalid/portal",
            "https://\(host)/jsxsd/sso.jsp?next=demo", "https://\(host)/jsxsd/login",
            "https://\(host)/jsxsd/login.jsp;jsessionid=synthetic", "https://\(host)/jsxsd/?ticket=ST-pending"
        ] {
            page.finish(at: URL(string: address))
            XCTAssertFalse(page.canConfirm)
        }
        page.finish(at: landing)
        let first = try XCTUnwrap(page.landing)
        XCTAssertTrue(page.canConfirm)
        XCTAssertNil(page.confirm(first, at: landing, cookies: []))
        XCTAssertNil(page.confirm(first, at: landing, cookies: [SchoolCookie(name: "pref", value: "a,b", host: host)]))
        XCTAssertTrue(page.hint?.contains("登录会话") == true)
        XCTAssertTrue(page.canConfirm)
        page.start()
        XCTAssertFalse(page.canConfirm)
        page.finish(at: landing)
        XCTAssertNil(page.confirm(first, at: landing, cookies: [cookie]))
        let reload = try XCTUnwrap(page.landing)
        XCTAssertNil(page.confirm(reload, at: landing.appendingPathComponent("changed"), cookies: [cookie]))
        XCTAssertFalse(page.canConfirm)
        page.finish(at: landing)
        page.fail()
        XCTAssertFalse(page.canConfirm)
        page.finish(at: landing)
        let stable = try XCTUnwrap(page.landing)
        XCTAssertEqual(page.confirm(stable, at: landing, cookies: [cookie]), [cookie])
        XCTAssertNil(page.confirm(stable, at: landing, cookies: [cookie]))
    }

    @MainActor
    func testRepeatedSetCookieAndWKRoundTrip() async throws {
        let browser = VerificationBrowser()
        let dataStore = browser.webView.configuration.websiteDataStore
        XCTAssertFalse(dataStore.isPersistent)
        XCTAssertEqual(browser.webView.customUserAgent, SchoolHTTPIdentity.userAgent)
        let url = try XCTUnwrap(URL(string: "https://bkjx.wust.edu.cn/jsxsd/"))
        let request = VerificationBrowser.loginRequest(url)
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), SchoolHTTPIdentity.userAgent)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept-Language"), "zh-CN,zh;q=0.9")
        let fields = [
            "JSESSIONID=app; Path=/jsxsd; Secure; HttpOnly; Expires=Wed, 09 Jun 2038 10:18:14 GMT",
            "JSESSIONID=root; Path=/; Secure; HttpOnly",
            "SERVERID=local; Path=/; Secure; HttpOnly",
            "SESSION=parent; Domain=.wust.edu.cn; Path=/; Secure; HttpOnly"
        ]
        for field in fields {
            let parsed = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": field], for: url)
            let cookie = try XCTUnwrap(parsed.first)
            XCTAssertTrue(cookie.isSecure)
            XCTAssertTrue(cookie.isHTTPOnly)
            await dataStore.httpCookieStore.setCookie(cookie)
        }
        let snapshot = await browser.cookieSnapshot()
        let cookies = try XCTUnwrap(SchoolAuthClient.verificationCookies(snapshot))
        XCTAssertEqual(Set(cookies.map(\.value)), ["app", "root", "local"])
        XCTAssertEqual(cookies.first { $0.value == "app" }?.path, "/jsxsd")
        XCTAssertNotNil(cookies.first { $0.value == "app" }?.expires)
        XCTAssertEqual(cookies.first { $0.value == "root" }?.path, "/")
        XCTAssertTrue(cookies.allSatisfy { $0.host == url.host })
    }

    @MainActor
    func testBzbWebKitHandoffRecognizesBothCASPathsAndRetainsRouting() async throws {
        let legacy = try XCTUnwrap(URL(string: "https://auth.wust.edu.cn/lyuapServer/login?service=https%3A%2F%2Fbkjx.wust.edu.cn%2Fjsxsd%2F"))
        let modern = try XCTUnwrap(URL(string: "https://auth.wust.edu.cn/authserver/login?service=https%3A%2F%2Fbkjx.wust.edu.cn%2Fjsxsd%2F"))
        let portal = try XCTUnwrap(URL(string: "https://bkjx.wust.edu.cn/jsxsd/framework/xsMain_new.jsp"))
        let browser = VerificationBrowser()
        let storage = browser.webView.configuration.websiteDataStore.httpCookieStore
        var page = VerificationPage()
        for url in [legacy, modern] {
            XCTAssertTrue(SchoolAuthClient.allowsVerificationNavigation(to: url))
            page.finish(at: url)
            XCTAssertFalse(page.canConfirm)
        }
        for (url, field) in [
            (portal, "bzb_jsxsd=portal-demo; Path=/jsxsd; HttpOnly"),
            (portal, "SERVERID=server-demo|1|2; path=/"),
            (modern, "JSESSIONID=auth-demo; Path=/authserver; Secure; HttpOnly"),
            (modern, "route=route-demo; Path=/authserver")
        ] {
            let parsed = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": field], for: url)
            let cookie = try XCTUnwrap(parsed.first)
            if cookie.name == "bzb_jsxsd" { XCTAssertTrue(cookie.isHTTPOnly) }
            await storage.setCookie(cookie)
        }
        page.finish(at: portal)
        let landing = try XCTUnwrap(page.landing)
        let snapshot = await browser.cookieSnapshot()
        let confirmed = try XCTUnwrap(page.confirm(landing, at: portal, cookies: snapshot))
        XCTAssertEqual(Set(confirmed.map(\.name)), ["bzb_jsxsd", "SERVERID", "JSESSIONID", "route"])
        XCTAssertEqual(confirmed.first { $0.name == "bzb_jsxsd" }?.path, "/jsxsd")
        XCTAssertEqual(confirmed.first { $0.name == "route" }?.host, modern.host)
        XCTAssertFalse(page.canConfirm)
    }

    @MainActor
    func testLoginFailureDiagnosticsShowSafeStagesWithoutCookieOrAccountValues() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let student = "202499990001"
        let cookies = [
            SchoolCookie(name: "bzb_jsxsd", value: "portal-test-value", host: "bkjx.wust.edu.cn", path: "/jsxsd"),
            SchoolCookie(name: "SERVERID", value: "sticky-test-value", host: "bkjx.wust.edu.cn"),
            SchoolCookie(name: "route", value: "routing-test-value", host: "auth.wust.edu.cn", path: "/authserver"),
            SchoolCookie(name: "SOURCEID_TGC", value: "cas-test-value", host: "auth.wust.edu.cn"),
            SchoolCookie(name: "student_\(student)", value: "ST-unrelated", host: "auth.wust.edu.cn")
        ]
        let store = try await schoolStore(folder, credentials: InMemoryCredentialStore(), network: ExpiredPortalTransport(),
                                          verification: AppSchoolVerification(handoff: cookies))
        let signedIn = await store.loginSchool(username: student, password: "password-test-value")
        XCTAssertFalse(signedIn)
        XCTAssertEqual(store.school.failure, .challengeRequired)
        let report = await store.diagnostics.report(outcome: .failure)
        XCTAssertTrue(report.contains("schoolLogin failure"))
        XCTAssertTrue(report.contains("reason=browserComplete|probeRedirect|casExchange|casLogin200|challengeRequired"))
        XCTAssertTrue(report.contains("hostCount=2 cookies=bzb_jsxsd,route,SERVERID,SOURCEID_TGC"))
        for secret in cookies.map(\.value) + [student, "password-test-value", "service=", "wust.edu.cn", "blankPage.jsp"] {
            XCTAssertFalse(report.contains(secret))
        }
    }

    @MainActor
    func testLoginAndSyncFailIndependently() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let credentials = InMemoryCredentialStore()
        let network = AppSchoolTransport()
        let store = try await schoolStore(folder, credentials: credentials, network: network)
        await network.breakSchedule()
        let signedIn = await store.loginSchool()
        XCTAssertTrue(signedIn)
        let scope = try XCTUnwrap(store.school.scope)
        await store.refreshSchoolTimetable(campus: .huangjiahu)
        XCTAssertEqual(store.school.state, .authenticated(scope))
        XCTAssertEqual(store.school.failure, .parseFailure)
        XCTAssertTrue(store.school.failureMessage?.contains("已登录") == true)
        XCTAssertNotNil(credentials.load(for: scope))
        let cache = try await store.persistence.loadSchool()
        XCTAssertEqual(cache?.scope, scope)
        XCTAssertNil(cache?.timetable)
        await network.expire()
        await store.refreshSchoolTimetable(campus: .huangjiahu)
        XCTAssertEqual(store.school.state, .expired(scope))
        XCTAssertEqual(store.school.failureMessage, SchoolSyncError.sessionExpired.schoolMessage)
        XCTAssertNil(credentials.load(for: scope))
        let retry = await store.loginSchool()
        XCTAssertFalse(retry)
        XCTAssertEqual(store.school.state, .signedOut)
        XCTAssertEqual(store.school.failureMessage, SchoolSyncError.sessionExpired.schoolLoginMessage)
    }

    @MainActor
    func testDeviceSaveFailureIsReportedBeforeSync() async throws {
        struct LockedStore: CredentialStore {
            func load(for scope: SchoolAccountScope) -> Data? { nil }
            func clear(for scope: SchoolAccountScope) {}
            func save(_ session: Data, for scope: SchoolAccountScope) throws { throw SchoolSyncError.storageFailure }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try await schoolStore(folder, credentials: LockedStore())
        let result = await store.loginSchool()
        XCTAssertFalse(result)
        XCTAssertEqual(store.school.state, .signedOut)
        XCTAssertEqual(store.school.failureMessage, SchoolSyncError.storageFailure.schoolLoginMessage)
        let cache = try await store.persistence.loadSchool()
        XCTAssertNil(cache)
    }

    @MainActor
    func testSchoolAndManualStoresStaySeparateAcrossRestoreAndLogout() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let credentials = InMemoryCredentialStore()
        let store = try await schoolStore(folder, credentials: credentials)
        try await store.loadExampleSchedule(campus: .huangjiahu)
        try await store.loadExampleGrades()
        let manual = store.manualCourses
        let grades = store.grades
        let courseFile = folder.appendingPathComponent("courses.json")
        let gradeFile = folder.appendingPathComponent("grades.json")
        let courseBytes = try Data(contentsOf: courseFile)
        let gradeBytes = try Data(contentsOf: gradeFile)
        await store.loginSchool()
        let scope = try XCTUnwrap(store.school.scope)
        await store.refreshSchoolTimetable(campus: .huangjiahu)
        await store.refreshSchoolGrades()
        XCTAssertEqual(store.courses.count, manual.count + 1)
        XCTAssertEqual(store.manualCourses, manual)
        XCTAssertEqual(store.grades, grades)
        XCTAssertEqual(store.school.grades?.entries.first?.name, "合成成绩")
        XCTAssertEqual(store.teachingWeek, .week(2))
        let synced = try XCTUnwrap(store.school.timetable?.courses.first)
        XCTAssertEqual(synced.source, .schoolSynced)
        let mixed = ScheduleExportBundle(exportedAtISO8601: "2026-09-07T00:00:00Z", termId: store.termId,
                                         campus: .huangjiahu, courses: store.courses)
        XCTAssertThrowsError(try ScheduleExportFile(mixed))
        let manualOnly = ScheduleExportBundle(exportedAtISO8601: mixed.exportedAtISO8601, termId: store.termId,
                                              campus: .huangjiahu, courses: store.manualCourses)
        let export = try ScheduleExportFile(manualOnly)
        XCTAssertFalse(export.text.contains(synced.name))
        XCTAssertFalse(export.text.contains("schoolSynced"))
        do {
            try await store.saveCourse(synced)
            XCTFail("A school course escaped into manual storage")
        } catch { XCTAssertEqual(error as? LocalPersistence.Problem, .unavailable) }
        for name in ["school-synced-terms.json", "school-synced-schedule.json", "school-scope.json"] {
            let file = folder.appendingPathComponent(name)
            XCTAssertEqual(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
            let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
            XCTAssertFalse(text.contains("合成成绩"))
            XCTAssertFalse(text.contains("JSESSIONID"))
        }
        let reopened = try await schoolStore(folder, credentials: credentials)
        XCTAssertEqual(reopened.school.scope, scope)
        XCTAssertEqual(reopened.courses, store.courses)
        XCTAssertNil(reopened.school.grades)
        await reopened.logoutSchool()
        XCTAssertEqual(reopened.school.state, .signedOut)
        XCTAssertEqual(reopened.courses, manual)
        XCTAssertEqual(reopened.grades, grades)
        XCTAssertTrue(reopened.school.terms.isEmpty)
        XCTAssertNil(credentials.load(for: scope))
        XCTAssertEqual(try Data(contentsOf: courseFile), courseBytes)
        XCTAssertEqual(try Data(contentsOf: gradeFile), gradeBytes)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)),
                       Set(["courses.json", "grades.json"]))
        let report = await store.diagnostics.report()
        XCTAssertTrue(report.contains("cookies=JSESSIONID"))
        for value in ["合成成绩", "合成教务课程", "JSESSIONID=", "demo", scope.id.uuidString] {
            XCTAssertFalse(report.contains(value))
        }
    }

    @MainActor
    func testSchoolSwitchInvalidatesScopeAndStaleDiskWrites() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let credentials = InMemoryCredentialStore()
        let store = try await schoolStore(folder, credentials: credentials)
        await store.loginSchool()
        await store.refreshSchoolTimetable(campus: .qingshan)
        await store.refreshSchoolGrades()
        let oldScope = try XCTUnwrap(store.school.scope)
        let oldSchedule = try XCTUnwrap(store.school.timetable)
        await store.loginSchool()
        let next = try XCTUnwrap(store.school.scope)
        XCTAssertNotEqual(next.id, oldScope.id)
        XCTAssertGreaterThan(next.generation, oldScope.generation)
        XCTAssertNil(credentials.load(for: oldScope))
        XCTAssertNil(store.school.grades)
        XCTAssertTrue(store.courses.isEmpty)
        do {
            try await store.persistence.saveSchoolSchedule(oldSchedule, scope: oldScope, now: store.now)
            XCTFail("A revoked scope wrote through a later login")
        } catch { XCTAssertEqual(error as? SchoolSyncError, .cancelled) }
        let cache = try await store.persistence.loadSchool()
        XCTAssertEqual(cache?.scope, next)
        XCTAssertNil(cache?.timetable)
    }

    @MainActor
    func testExpiryRevokesGradesEvenWhenKeychainCleanupFails() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let network = AppSchoolTransport()
        let store = try await schoolStore(folder, credentials: FailingCredentialCleanup(), network: network)
        try await store.loadExampleGrades()
        let manual = store.grades
        await store.loginSchool()
        let scope = try XCTUnwrap(store.school.scope)
        await store.refreshSchoolGrades()
        XCTAssertNotNil(store.school.grades)
        await network.expire()
        await store.refreshSchoolGrades()
        XCTAssertEqual(store.school.state, .expired(scope))
        XCTAssertEqual(store.school.failure, .storageFailure)
        XCTAssertNil(store.school.grades)
        XCTAssertNil(store.school.gradeSync)
        XCTAssertNil(store.school.scope)
        XCTAssertEqual(store.grades, manual)
    }

    @MainActor
    func testDelayedScopeActivationCannotReplaceANewerLogin() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let persistence = LocalPersistence(directory: folder)
        let first = UUID()
        let second = UUID()
        try await persistence.prepareSchoolLogin(first, keychain: nil)
        try await persistence.clearSchool()
        let current = SchoolAccountScope(generation: 2)
        try await persistence.prepareSchoolLogin(second, keychain: nil)
        try await persistence.beginSchool(current, login: second, now: .distantPast)
        do {
            try await persistence.beginSchool(SchoolAccountScope(generation: 1), login: first, now: .distantPast)
            XCTFail("A late login wrote over the active school account")
        } catch { XCTAssertEqual(error as? SchoolSyncError, .cancelled) }
        let disk = try await persistence.loadSchool()
        XCTAssertEqual(disk?.scope, current)
    }

    @MainActor
    func testCorruptSchoolScheduleAndTermsRecoverWithoutErasingManualData() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let credentials = InMemoryCredentialStore()
        let initial = try await schoolStore(folder, credentials: credentials)
        try await initial.loadExampleSchedule(campus: .huangjiahu)
        await initial.loginSchool()
        await initial.refreshSchoolTimetable(campus: .huangjiahu)
        let file = folder.appendingPathComponent("school-synced-schedule.json")
        try Data("{".utf8).write(to: file)
        let store = try await schoolStore(folder, credentials: credentials)
        XCTAssertEqual(store.school.failure, .parseFailure)
        XCTAssertNil(store.school.timetable)
        XCTAssertEqual(store.courses, initial.manualCourses)
        XCTAssertEqual(store.school.terms, initial.school.terms)
        XCTAssertEqual(try Data(contentsOf: file), Data("{".utf8))
        await store.refreshSchoolTimetable(campus: .huangjiahu)
        XCTAssertNil(store.school.failure)
        XCTAssertEqual(store.courses, initial.courses)
        try Data("{".utf8).write(to: folder.appendingPathComponent("school-synced-terms.json"))
        let refreshed = try await schoolStore(folder, credentials: credentials)
        XCTAssertEqual(refreshed.school.failure, .parseFailure)
        XCTAssertTrue(refreshed.school.terms.isEmpty)
        XCTAssertEqual(refreshed.courses, initial.courses)
    }

    @MainActor
    func testBadSchoolRefreshPreservesLastSuccessfulSchedule() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let network = AppSchoolTransport()
        let store = try await schoolStore(folder, credentials: InMemoryCredentialStore(), network: network)
        await store.loginSchool()
        await store.refreshSchoolTimetable(campus: .qingshan)
        let schedule = try XCTUnwrap(store.school.timetable)
        let file = folder.appendingPathComponent("school-synced-schedule.json")
        let bytes = try Data(contentsOf: file)
        await network.emptySchedule()
        await store.refreshSchoolTimetable(campus: .qingshan)
        XCTAssertEqual(store.school.failure, .parseFailure)
        XCTAssertEqual(store.school.timetable, schedule)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        await network.breakSchedule()
        await store.refreshSchoolTimetable(campus: .qingshan)
        XCTAssertEqual(store.school.failure, .parseFailure)
        XCTAssertEqual(store.school.timetable, schedule)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    @MainActor
    func testManualTermSelectionDuringSyncSurvivesReopen() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let network = AppSchoolTransport()
        let credentials = InMemoryCredentialStore()
        let store = try await schoolStore(folder, credentials: credentials, network: network)
        await store.loginSchool()
        await network.holdSchedule()
        let refresh = Task { await store.refreshSchoolTimetable(campus: .qingshan) }
        await network.waitForSchedule()
        try await store.selectTerm("2026-2027-2", week1: nil)
        await network.resumeSchedule()
        await refresh.value
        XCTAssertEqual(store.school.timetable?.termId, "2026-2027-1")
        XCTAssertEqual(store.termId, "2026-2027-2")
        let reopened = try await schoolStore(folder, credentials: credentials)
        XCTAssertEqual(reopened.termId, "2026-2027-2")
        XCTAssertTrue(reopened.courses.isEmpty)
        await reopened.refreshSchoolTimetable(termId: "2026-2027-1", campus: .huangjiahu)
        XCTAssertEqual(reopened.termId, "2026-2027-1")
        await reopened.logoutSchool()
        XCTAssertEqual(reopened.termId, "2026-2027-2")
    }

    @MainActor
    func testSwitchWhileSchoolTimetableIsInFlight() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let network = AppSchoolTransport()
        let credentials = InMemoryCredentialStore()
        let store = try await schoolStore(folder, credentials: credentials, network: network)
        await store.loginSchool()
        let first = try XCTUnwrap(store.school.scope)
        await network.holdSchedule()
        let refresh = Task { await store.refreshSchoolTimetable(campus: .huangjiahu) }
        await network.waitForSchedule()
        await store.logoutSchool()
        await store.loginSchool()
        let second = try XCTUnwrap(store.school.scope)
        await network.resumeSchedule()
        await refresh.value
        XCTAssertNotEqual(first, second)
        XCTAssertNil(store.school.failure)
        XCTAssertNil(store.school.timetable)
        XCTAssertNil(credentials.load(for: first))
        let reopened = try await schoolStore(folder, credentials: credentials)
        XCTAssertEqual(reopened.school.scope, second)
        XCTAssertNil(reopened.school.timetable)
    }

    func testFreshInstallRequiresBothMarkersAndRetriesFailedWipe() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        var wipes = 0
        XCTAssertThrowsError(try SchoolInstallation.prepare(directory: folder, defaults: defaults) {
            throw SchoolSyncError.storageFailure
        })
        for _ in 0..<2 { try SchoolInstallation.prepare(directory: folder, defaults: defaults) { wipes += 1 } }
        XCTAssertEqual(wipes, 1)
        try FileManager.default.removeItem(at: folder.appendingPathComponent(".school-installation"))
        try SchoolInstallation.prepare(directory: folder, defaults: defaults) { wipes += 1 }
        defaults.removePersistentDomain(forName: suite)
        try SchoolInstallation.prepare(directory: folder, defaults: defaults) { wipes += 1 }
        XCTAssertEqual(wipes, 3)
    }

    @MainActor
    func testCancelledChallengeIgnoresStaleCompletion() async throws {
        let presenter = InteractiveChallengeHandler()
        let url = try XCTUnwrap(URL(string: "https://auth.wust.edu.cn/authserver/login"))
        let old = Task { try await presenter.handle(.slider, at: url, cookies: []) }
        for _ in 0..<100 where presenter.prompt == nil { await Task.yield() }
        let first = try XCTUnwrap(presenter.prompt)
        old.cancel()
        guard case .cancelled = try await old.value else { return XCTFail("A cancelled challenge was accepted") }
        XCTAssertNil(presenter.prompt)
        let new = Task { try await presenter.handle(.imageCaptcha, at: url, cookies: []) }
        for _ in 0..<100 where presenter.prompt == nil { await Task.yield() }
        let second = try XCTUnwrap(presenter.prompt)
        presenter.resolve(first.id, with: .completed(cookies: []))
        XCTAssertEqual(presenter.prompt?.id, second.id)
        presenter.cancel()
        guard case .cancelled = try await new.value else { return XCTFail("An old completion reached a new prompt") }
        XCTAssertNil(presenter.prompt)
    }

    #if DEBUG
    @MainActor
    func testSchoolPreviewIsolatedFromPermanentStorageAndLiveLogin() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = try XCTUnwrap(CampusCalendar.date("2026-09-07"))
        let store = AppStore(now: now, isUITest: true, persistence: LocalPersistence(directory: folder))
        await store.loadLocalData()
        store.seedSchoolSync()
        XCTAssertNil(store.school.keychain)
        XCTAssertEqual(store.teachingWeek, .week(2))
        XCTAssertTrue(store.manualCourses.isEmpty)
        XCTAssertFalse(store.courses.isEmpty)
        XCTAssertTrue(store.courses.allSatisfy { $0.source == .schoolSynced })
        XCTAssertTrue(store.grades.isEmpty)
        XCTAssertEqual(store.school.grades?.entries.count, AcademicExamples.grades.count)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        await store.logoutSchool()
        await store.loginSchool()
        XCTAssertNil(store.school.presenter.prompt)
        XCTAssertEqual(store.school.failure, .challengeRequired)
        XCTAssertTrue(store.courses.isEmpty)
        XCTAssertNil(store.school.grades)
    }
    #endif

    func testCASSharedCBCVector() throws {
        let input = Data((String(repeating: "A", count: 64) + "样例+ &=✓").utf8)
        let ciphertext = try SystemCASPasswordEncryption().encrypt(input, key: Data("0123456789abcdef".utf8),
                                                                  iv: Data(repeating: 0x42, count: 16))
        XCTAssertEqual(input.count, 77)
        XCTAssertEqual(ciphertext.count, 80)
        XCTAssertEqual(ciphertext.base64EncodedString(),
            "vCZPP5h7vDdCK9yJlpLyMnEXqmd06GOX2/lHrThhoEFvZaJflhcbP3Y7Ko7Y8/KqoMa3XgmYB/nZCSlmIXD5XnexquEJSJxhNFlKgxov86k=")
    }

    func testCASSystemEncryptionIsPaddedAndRejectsBadLengths() throws {
        let cipher = SystemCASPasswordEncryption()
        let block = Data(repeating: 0, count: 16)
        // AES-128 zero key, zero IV and one all-zero plaintext block.
        let sample = try cipher.encrypt(block, key: block, iv: block)
        XCTAssertEqual(sample.prefix(16).map { String(format: "%02x", $0) }.joined(), "66e94bd4ef8a2c3b884cfa59ca342b2e")
        for length in [16, 24, 32] {
            let output = try cipher.encrypt(block, key: Data(repeating: 0, count: length), iv: block)
            XCTAssertEqual(output.count, 32)
            XCTAssertNotEqual(Data(output.prefix(16)), block)
        }
        XCTAssertThrowsError(try cipher.encrypt(block, key: Data(), iv: block))
    }

    @MainActor
    func testOfflineStore() async throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-07T09:00:00+08:00"))
        let store = AppStore(now: now, isUITest: true)
        XCTAssertEqual(store.terms?.terms.count, 2)
        XCTAssertEqual(store.teachingWeek, .unconfirmed(termId: "2026-2027-1"))
        XCTAssertTrue(store.courses.isEmpty)
        XCTAssertTrue(store.grades.isEmpty)
        XCTAssertTrue(store.food is MockFoodService)
        let row = try XCTUnwrap(AcademicExamples.courses(termId: store.termId, campus: .huangjiahu).first)
        XCTAssertEqual(TodayAgendaEngine.clockRange(for: row, campusTimes: store.times(.huangjiahu)), "08:20–10:00")
        XCTAssertEqual(TodayAgendaEngine.clockRange(for: row, campusTimes: store.times(.qingshan)), "08:00–09:40")
        await store.logLaunch()
        let entries = await store.diagnostics.entries()
        XCTAssertEqual(entries.map(\.action), [.loadTerms, .loadBundle])
        XCTAssertTrue(entries.allSatisfy { $0.outcome == .success })
        XCTAssertEqual(entries.first?.outcome, .success)
        XCTAssertEqual(entries.first?.channel, store.channel)
        XCTAssertEqual(entries.first?.action, .loadTerms)
    }

    @MainActor
    private func openLocalStore(_ directory: URL) async throws -> AppStore {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-07T09:00:00+08:00"))
        let store = AppStore(now: now, isUITest: true, persistence: LocalPersistence(directory: directory))
        await store.loadLocalData()
        return store
    }

    @MainActor
    func testLocalRoundTripCRUDAndIndependentTermSettings() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try await openLocalStore(folder)
        XCTAssertTrue(store.local.problems.isEmpty)
        let course = try XCTUnwrap(AcademicExamples.courses(termId: store.termId, campus: .huangjiahu).first)
        let grade = try XCTUnwrap(AcademicExamples.grades.first)
        try await store.saveCourse(course)
        try await store.saveGrade(grade)
        let wednesday = try XCTUnwrap(CampusCalendar.date("2026-09-02"))
        try await store.selectTerm("2026-2027-1", week1: wednesday)
        XCTAssertEqual(store.local.terms.overrides.first?.week1Monday, "2026-08-31")
        XCTAssertEqual(store.teachingWeek, .week(2))
        XCTAssertEqual(store.agenda(campus: .huangjiahu).nextOrCurrentLesson?.status, .inProgress(remainingMinutes: 60))
        XCTAssertEqual(store.agenda(campus: .qingshan).nextOrCurrentLesson?.status, .inProgress(remainingMinutes: 40))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)),
                       Set(["courses.json", "grades.json", "term-overrides.json"]))
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        let reopened = try await openLocalStore(folder)
        XCTAssertEqual(reopened.courses, [course])
        XCTAssertEqual(reopened.grades, [grade])
        XCTAssertEqual(reopened.local.terms, store.local.terms)
        try await reopened.selectTerm("2026-2027-2", week1: nil)
        XCTAssertTrue(reopened.courses.isEmpty)
        XCTAssertEqual(reopened.teachingWeek, .unconfirmed(termId: "2026-2027-2"))
        let spring = try await openLocalStore(folder)
        XCTAssertEqual(spring.termId, "2026-2027-2")
        XCTAssertEqual(spring.local.terms.overrides.first?.termId, "2026-2027-1")
        try await spring.selectTerm("2026-2027-1", week1: nil)
        XCTAssertEqual(spring.teachingWeek, .unconfirmed(termId: "2026-2027-1"))
        XCTAssertEqual(spring.courses, [course])
        let edited = try LocalCourse(id: course.id, name: "编辑课程", day: 3, startSection: 5, endSection: 6,
                                     weeksRaw: "3", parsedWeeks: [3], campus: .qingshan, termId: spring.termId)
        try await spring.saveCourse(edited)
        XCTAssertEqual(spring.courses, [edited])
        try await spring.deleteCourse(edited.id)
        try await spring.deleteGrade(grade.id)
        let cleared = try await openLocalStore(folder)
        XCTAssertTrue(cleared.courses.isEmpty)
        XCTAssertTrue(cleared.grades.isEmpty)
        let report = await store.diagnostics.report()
        for action in ["saveCourse", "saveGrade", "updateTermOverride"] { XCTAssertTrue(report.contains(action)) }
        for field in [course.name, course.teacher, course.location, grade.code, grade.term] {
            XCTAssertFalse(report.contains(field))
        }
    }

    @MainActor
    func testCorruptFallbackPreservesBytesAndOtherStores() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let initial = try await openLocalStore(folder)
        try await initial.loadExampleGrades()
        let damaged = folder.appendingPathComponent("courses.json")
        let future = folder.appendingPathComponent("term-overrides.json")
        try Data("{".utf8).write(to: damaged)
        try Data(#"{"schemaVersion":99}"#.utf8).write(to: future)
        let store = try await openLocalStore(folder)
        XCTAssertEqual(store.local.problems[.courses], .corrupt)
        XCTAssertEqual(store.local.problems[.terms], .newerVersion)
        XCTAssertTrue(store.courses.isEmpty)
        XCTAssertEqual(store.grades, initial.grades)
        do {
            try await store.loadExampleSchedule(campus: .huangjiahu)
            XCTFail("Corrupt store was overwritten")
        } catch { XCTAssertEqual(error as? LocalPersistence.Problem, .corrupt) }
        XCTAssertTrue(store.courses.isEmpty)
        XCTAssertEqual(try Data(contentsOf: damaged), Data("{".utf8))
        do {
            try await store.resetCorruptFile(.terms)
            XCTFail("A newer schema cannot be reset as corrupt")
        } catch { XCTAssertEqual(error as? LocalPersistence.Problem, .unavailable) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: future.path))
        try await store.resetCorruptFile(.courses)
        try await store.loadExampleSchedule(campus: .huangjiahu)
        let recovered = try await openLocalStore(folder)
        XCTAssertTrue(recovered.hasExamples)
        XCTAssertEqual(recovered.courses, store.courses)
        try await recovered.removeExampleSchedule()
        XCTAssertTrue(recovered.courses.isEmpty)
    }

    @MainActor
    func testPreviewApplyUndoAndProtectedExport() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try await openLocalStore(folder)
        let first = try XCTUnwrap(AcademicExamples.courses(termId: store.termId, campus: .huangjiahu).first)
        try await store.saveCourse(first)
        let input = """
        {"version":1,"result":{"provider":"wust","lessons":[
          {"name":"示例冲突","day":1,"sections":"1-2","weeks":"2-6周"},
          {"name":"示例待定","day":4,"sections":"3-4","weeks":"另行通知"}]}}
        """
        let preview = try await store.importPreview(Data(input.utf8), campus: .huangjiahu)
        XCTAssertEqual(store.courses, [first])
        XCTAssertEqual(preview.newCount, 2)
        XCTAssertEqual(preview.conflictCount, 1)
        XCTAssertEqual(preview.unconfirmedCount, 1)
        try await store.applyImport(preview)
        XCTAssertEqual(store.courses.count, 3)
        let repeated = try await store.importPreview(Data(input.utf8), campus: .huangjiahu)
        XCTAssertEqual(repeated.duplicateCount, 2)
        let bundle = ScheduleExportBundle(exportedAtISO8601: ISO8601DateFormatter().string(from: store.now),
                                          termId: store.termId, campus: .huangjiahu, courses: store.courses)
        let file = try ScheduleExportFile(bundle)
        let data = try ScheduleFiles.read(file.url)
        XCTAssertEqual(try JSONDecoder().decode(ScheduleExportBundle.self, from: data), bundle)
        XCTAssertEqual(Data(file.text.utf8), data)
        let copied = try await openLocalStore(folder)
        XCTAssertEqual(copied.courses, store.courses)
        try await store.undoImport()
        XCTAssertEqual(store.courses, [first])
        let reopened = try await openLocalStore(folder)
        XCTAssertEqual(reopened.courses, [first])
        let report = await store.diagnostics.report()
        XCTAssertTrue(report.contains("importSchedule"))
        XCTAssertTrue(report.contains("undoImport"))
        XCTAssertFalse(report.contains("示例冲突"))
    }

    @MainActor
    func testGradeStoreDualModeEditAndClear() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try await openLocalStore(folder)
        try await store.loadExampleGrades()
        let summary = store.gradeSummary
        XCTAssertEqual(summary.allAttempts?.count, 4)
        XCTAssertEqual(summary.latestAttempt?.count, 3)
        XCTAssertEqual(summary.allAttempts?.credits, Decimal(string: "14.5"))
        XCTAssertEqual(summary.latestAttempt?.credits, Decimal(string: "10.5"))
        XCTAssertEqual(summary.skipped.count, 1)
        let all = try XCTUnwrap(summary.allAttempts)
        let latest = try XCTUnwrap(summary.latestAttempt)
        XCTAssertEqual(NSDecimalNumber(decimal: all.gpa).doubleValue, 49.7 / 14.5, accuracy: 0.000001)
        XCTAssertEqual(NSDecimalNumber(decimal: latest.gpa).doubleValue, 39.7 / 10.5, accuracy: 0.000001)
        let old = try XCTUnwrap(store.grades.last)
        let edited = LocalGradeEntry(id: old.id, term: old.term, code: old.code, name: old.name, credit: "1", point: "3")
        try await store.saveGrade(edited)
        XCTAssertEqual(store.grades.count, 5)
        XCTAssertTrue(store.gradeSummary.skipped.isEmpty)
        let saved = try await openLocalStore(folder)
        XCTAssertEqual(saved.grades, store.grades)
        try await saved.clearGrades()
        let cleared = try await openLocalStore(folder)
        XCTAssertTrue(cleared.grades.isEmpty)
        XCTAssertNil(cleared.gradeSummary.allAttempts)
    }

    @MainActor
    func testRemovingExamplesAndUndoingAnImportPreserveSubsequentEdits() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try await openLocalStore(folder)
        try await store.loadExampleSchedule(campus: .huangjiahu)
        let savedExample = try XCTUnwrap(store.courses.first)
        let edited = try LocalCourse(id: savedExample.id, name: "保留课程", day: 2, startSection: 6, endSection: 6,
                                     weeksRaw: "3", parsedWeeks: [3], campus: .huangjiahu, termId: store.termId)
        try await store.saveCourse(edited)
        try await store.removeExampleSchedule()
        XCTAssertEqual(store.courses, [edited])
        let input = """
        {"version":1,"result":{"provider":"wust","lessons":[
          {"name":"课程甲","day":1,"sections":"1-2","weeks":"1-6周"},
          {"name":"课程乙","day":4,"sections":"3-4","weeks":"1-6周"}]}}
        """
        let preview = try await store.importPreview(Data(input.utf8), campus: .huangjiahu)
        try await store.applyImport(preview)
        let imported = try XCTUnwrap(preview.courses.first)
        let updated = try LocalCourse(id: imported.id, name: "已编辑", day: 3, startSection: 7, endSection: 8,
                                      weeksRaw: "1", parsedWeeks: [1], campus: .huangjiahu, termId: store.termId)
        try await store.saveCourse(updated)
        try await store.undoImport()
        XCTAssertEqual(store.courses, [edited, updated])
        let reopened = try await openLocalStore(folder)
        XCTAssertEqual(reopened.courses, [edited, updated])
        XCTAssertFalse(reopened.hasExamples)
    }

    func testFiveAppResources() throws {
        for name in ["native-index", "curricula-manifest", "majors", "coder", "guides"] {
            XCTAssertNotNil(Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Data"), name)
        }
        let index = try XCTUnwrap(Bundle.main.url(forResource: "native-index", withExtension: "json",
                                                  subdirectory: "Data"))
        let catalog = try CampusCatalog(directory: index.deletingLastPathComponent())
        XCTAssertEqual(catalog.native.curricula.records.count, 333)
        XCTAssertEqual(catalog.native.curricula.collections.count, 4)
        XCTAssertEqual(catalog.native.curricula.records.filter(\.documents.isEmpty).count, 19)
        XCTAssertEqual(catalog.manifest.count, 404)
        XCTAssertEqual(catalog.native.contests.mapValues(\.count), ["2024": 253, "2025": 224])
        XCTAssertEqual(catalog.native.navigation.count, 12)
        XCTAssertEqual(catalog.native.navigation.flatMap(\.links).count, 78)
        XCTAssertEqual(catalog.native.places.count, 17)
        XCTAssertEqual(catalog.majors.colleges.count, 22)
        XCTAssertEqual(catalog.majors.colleges.flatMap(\.majors).count, 76)
        XCTAssertEqual(catalog.coder.labs.count, 21)
        XCTAssertEqual(catalog.coder.blogs.count, 7)
        XCTAssertGreaterThanOrEqual(catalog.guides.guides.count, 6)
        XCTAssertEqual(catalog.search.search("入学").first?.results.first?.title, "新生入学办理")
    }

    func testScheduleSlotsGroupClashesAndKeepOtherWeeksApart() throws {
        func course(_ name: String, _ start: Int, _ end: Int, weeks: [Int], day: Int = 5) throws -> LocalCourse {
            try LocalCourse(name: name, day: day, startSection: start, endSection: end, weeksRaw: "合成周次",
                            parsedWeeks: weeks, campus: .huangjiahu, termId: "2026-2027-1")
        }
        let courses = try [course("甲", 1, 2, weeks: [2]), course("乙", 2, 3, weeks: [2]),
                           course("丙", 3, 4, weeks: [3]), course("丁", 5, 6, weeks: [3]),
                           course("戊", 6, 6, weeks: [4]), course("己", 9, 10, weeks: [2, 3]),
                           course("庚", 1, 2, weeks: [2], day: 7)]
        let monday = try XCTUnwrap(CampusCalendar.date("2026-09-07"))
        let days = ScheduleDay.week(2, monday: monday, courses: courses, times: [])
        XCTAssertEqual(days.map(\.id), Array(1...7))
        XCTAssertEqual(days[4].monthAndDay?.month, 9)
        XCTAssertEqual(days[4].monthAndDay?.day, 11)
        XCTAssertEqual(days[6].slots.flatMap(\.courses).map(\.name), ["庚"])

        // 乙 overlaps 甲. 丙 belongs to another week, so it joins their place without stretching it.
        let slots = days[4].slots
        XCTAssertEqual(slots.map(\.id), ["5.1", "5.5", "5.9"])
        XCTAssertEqual(slots.map(\.end), [3, 6, 10])
        XCTAssertEqual(slots.map(\.hasConflict), [true, false, false])
        XCTAssertEqual(slots.map(\.hasMore), [true, true, false])
        XCTAssertEqual(slots[0].lessons.map(\.course.name), ["甲", "乙"])
        XCTAssertEqual(slots[0].others.map(\.name), ["丙"])
        XCTAssertTrue(slots[1].lessons.isEmpty)
        XCTAssertEqual(slots[1].others.map(\.name), ["丁", "戊"])
        XCTAssertEqual(slots[2].courses.map(\.name), ["己"])

        let undated = ScheduleDay.week(nil, monday: nil, courses: courses, times: [])
        XCTAssertTrue(undated.allSatisfy { $0.slots.isEmpty && $0.monthAndDay == nil })
    }

    func testTimetableLabels() {
        let times = [["08:20", "09:05"], ["09:15", "10:00"], ["10:20", "11:05"]]
        let blocks = SectionBlock.blocks(count: 5, times: times)
        XCTAssertEqual(blocks.map(\.first), [1, 3, 5])
        XCTAssertEqual(blocks.map(\.last), [2, 4, 5])
        XCTAssertEqual(blocks.map(\.start), ["08:20", "10:20", nil])
        XCTAssertEqual(blocks.map(\.end), ["10:00", nil, nil])
        XCTAssertEqual(termTitle("2026-2027-1"), "2026-2027 第 1 学期")
        XCTAssertEqual(termTitle("未知学期"), "未知学期")
        XCTAssertEqual([35, 60, 80].map { durationText(minutes: $0) }, ["35 分钟", "1 小时", "1 小时 20 分钟"])
        for name in ["高等数学", "C语言程序设计", "大学物理实验A"] {
            XCTAssertTrue(breaksAfterTwo(name, capacity: 3.4), name)
        }
        for name in ["", "体育课", "计算机网络", "马克思主义原理", "Java", "教一楼 203"] {
            XCTAssertFalse(breaksAfterTwo(name, capacity: 3.4), name)
        }
        XCTAssertFalse(breaksAfterTwo("高等数学", capacity: 4))
    }

    /// Every colour exists in the catalogue, and light, dark and both high-contrast values differ as specified.
    @MainActor
    func testPalette() throws {
        func hex(_ name: String, _ style: UIUserInterfaceStyle, _ contrast: UIAccessibilityContrast) throws -> String {
            let traits = UITraitCollection { traits in
                traits.userInterfaceStyle = style
                traits.accessibilityContrast = contrast
            }
            let color = try XCTUnwrap(UIColor(named: name, in: .main, compatibleWith: traits), name)
            var (red, green, blue, alpha) = (CGFloat.zero, CGFloat.zero, CGFloat.zero, CGFloat.zero)
            color.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            XCTAssertEqual(alpha, 1, name)
            return [red, green, blue].map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
        }
        let expected: [(String, [String])] = [
            ("WikiCanvas", ["F2F2F7", "000000", "EBEBF0", "000000"]),
            ("WikiCard", ["FFFFFF", "1C1C1E", "FFFFFF", "242426"]),
            ("WikiInk2", ["56575E", "ABACB4", "3A3B41", "D4D5DB"]),
            ("WikiTint", ["1649B7", "84ABFF", "0F3A99", "B1C9FF"]),
            ("WikiHero", ["1649B7", "1A469F", "0F3A99", "12377F"]),
            ("WikiBadgeGray", ["62646C", "66686F", "54565D", "54565D"]),
            ("WikiCourseBlue", ["3E66B3", "395487", "32569B", "314874"]),
            ("WikiCoursePurple", ["8B4C95", "6C4373", "7B4284", "5F3B65"])
        ]
        for (name, values) in expected {
            XCTAssertEqual(try hex(name, .light, .normal), values[0], name)
            XCTAssertEqual(try hex(name, .dark, .normal), values[1], name)
            XCTAssertEqual(try hex(name, .light, .high), values[2], name)
            XCTAssertEqual(try hex(name, .dark, .high), values[3], name)
        }
        for token in LocalCourse.colors {
            for prefix in ["WikiCourse", "WikiMark"] { XCTAssertNotNil(UIColor(named: prefix + token.capitalized)) }
        }
    }

    /// A misspelt symbol would leave an empty badge.
    @MainActor
    func testEntrySymbolsAndLinks() throws {
        let groups = CampusTopic.allCases.flatMap(\.groups)
        let icons = (HomeTool.study + HomeTool.life).map(\.icon) + groups.flatMap(\.entries).map(\.icon)
        for icon in icons { XCTAssertNotNil(UIImage(systemName: icon.symbol), icon.symbol) }
        XCTAssertEqual(HomeTool.study.map(\.title),
                       ["绩点计算", "成绩查询", "平均分", "培养方案", "竞赛查询", "上课时间", "第二课堂", "图书馆"])
        XCTAssertEqual(HomeTool.life.map(\.title), ["查宿舍", "校车", "食堂美食", "快递外卖", "校区地点", "住宿生活"])
        XCTAssertEqual(CampusTopic.allCases.map(\.title), ["概览", "校园", "学习", "生活", "Coder", "关于"])
        XCTAssertEqual(CampusTopic.overview.groups.map(\.title), ["校园指南", "校园生活", "技术交流"])
        for url in [WebPage.average, WebPage.dorm, WebPage.library, WebPage.shuttle, WebPage.secondClass] {
            XCTAssertEqual(ContractValidator.safeHTTPSURL(url.absoluteString), url)
        }

        let index = try XCTUnwrap(Bundle.main.url(forResource: "native-index", withExtension: "json", subdirectory: "Data"))
        let catalog = try CampusCatalog(directory: index.deletingLastPathComponent())
        for entry in groups.flatMap(\.entries) {
            XCTAssertNotEqual(catalog.entryTitle(entry.path), entry.path, "No published title")
            if case .guide = entry.target { XCTAssertNotNil(catalog.guide(entry.path), entry.path) }
        }
        XCTAssertEqual(catalog.entryTitle("/study/course-grade-stats"), "平均分")
        XCTAssertEqual(catalog.entryDescription("/campus/accommodation"), "宿舍信息、环境配置、缴费")
        XCTAssertEqual(catalog.entryDescription("/life/food"), "")
    }

    func testHomeLayout() {
        var layout = HomeLayout()
        XCTAssertEqual(layout.rawValue, "timetable,exams,study,life,clock")
        XCTAssertEqual(layout.visible, [.timetable, .study, .life])
        XCTAssertEqual(HomeLayout(rawValue: ""), layout)
        layout.move(from: [2], to: 0)
        XCTAssertEqual(layout.editable, [.life, .timetable, .study])
        XCTAssertEqual(layout.order, [.life, .timetable, .exams, .study])
        layout.hidden.insert(.study)
        layout.showsClock = false
        XCTAssertEqual(layout.visible, [.life, .timetable])
        XCTAssertEqual(HomeLayout(rawValue: layout.rawValue), layout)
        // Unknown and repeated names are ignored, and a missing section follows the one it usually follows.
        XCTAssertEqual(HomeLayout(rawValue: "study,wallet,study,timetable").order, [.study, .life, .timetable, .exams])
        var same = HomeLayout()
        same.move(from: [0], to: 1)
        XCTAssertEqual(same, HomeLayout())
    }

    @MainActor
    func testDayTimelineAndDigest() throws {
        let store = AppStore(now: Date(), isUITest: true)
        let courses = AcademicExamples.courses(termId: "2026-2027-1", campus: .huangjiahu)
        func lessons(_ clock: String, day: Int = 1) throws -> [ScheduledLesson] {
            let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-07T\(clock):00+08:00"))
            XCTAssertEqual(DayTimeline.clock(DayTimeline.minutes(now)), clock)
            return TodayAgendaEngine.lessons(courses: courses, week: 2, day: day,
                                             campusTimes: store.times(.huangjiahu), now: now)
        }
        let morning = DayDigest(try lessons("09:41"))
        XCTAssertEqual(morning.periods, 3)
        XCTAssertEqual(morning.compact.map(\.course.name), ["高等数学"])
        XCTAssertEqual(morning.note(morning.lessons[0])?.text, "还剩 19 分钟")
        XCTAssertEqual(morning.note(morning.lessons[1])?.text, "39 分钟后开始")
        XCTAssertNil(morning.note(morning.lessons[2]))
        // Between two lessons the next one shows, and after the last one it stays.
        XCTAssertEqual(DayDigest(try lessons("13:00")).focus?.course.name, "程序设计")
        XCTAssertEqual(DayDigest(try lessons("21:00")).focus?.course.name, "程序设计")
        let friday = DayDigest(try lessons("09:41", day: 5))
        XCTAssertFalse(friday.folds)
        XCTAssertEqual(friday.compact.count, 3)
        XCTAssertNil(DayDigest([]).focus)

        let timeline = try XCTUnwrap(DayTimeline(morning.lessons))
        XCTAssertEqual([timeline.first, timeline.last].map(DayTimeline.clock), ["08:00", "16:00"])
        XCTAssertEqual(timeline.position(12 * 60), 0.5)
        XCTAssertEqual(timeline.position(0), 0)
        XCTAssertNil(DayTimeline([]))
    }

    func testGradeSelection() throws {
        func grade(_ code: String, _ term: String, _ point: String, _ kind: GradeAttemptType = .regular,
                   replacing: String? = nil) -> LocalGradeEntry {
            LocalGradeEntry(term: term, code: code, name: code, credit: "2", point: point, attemptType: kind,
                            replacementTerm: replacing)
        }
        let first = grade("甲", "2025-2026-1", "2.5")
        let retake = grade("甲", "2025-2026-2", "3.8", .retake)
        let invalid = grade("甲", "2026-2027-1", "")
        let loose = [grade("", "2025-2026-1", "3"), grade("", "2025-2026-1", "4")]
        let regular = grade("乙", "2025-2026-2", "1")
        let makeup = grade("乙", "2025-2026-2", "2", .makeup)
        let entries = [first, retake, invalid] + loose + [makeup, regular]
        XCTAssertEqual(GradeSelection.ordered(entries).map(\.id),
                       [invalid, retake, first, loose[0], loose[1], makeup, regular].map(\.id))
        var selection = GradeSelection()
        XCTAssertEqual(selection.selected(in: entries).map(\.id), [retake, loose[0], loose[1], makeup].map(\.id))
        selection.toggle(first, in: entries)
        selection.toggle(loose[0], in: entries)
        selection.toggle(invalid, in: entries)
        XCTAssertEqual(selection.selected(in: entries).map(\.id), [first, retake, loose[1], makeup].map(\.id))
        // A second tap returns to the default.
        selection.toggle(first, in: entries)
        XCTAssertFalse(selection.contains(first, in: entries))

        let samples = AcademicExamples.grades
        let chosen = GPACalculator.summarize(GradeSelection().selected(in: samples)).allAttempts
        XCTAssertEqual(chosen?.count, 3)
        XCTAssertEqual(chosen?.credits, Decimal(string: "10.5"))
        // With clean records the choice equals the calculator's own latest attempts.
        XCTAssertEqual(chosen?.gpa, GPACalculator.summarize(samples).latestAttempt?.gpa)
    }

    @MainActor
    func testWeekChipsAndGridMetrics() throws {
        let courses = AcademicExamples.courses(termId: "2026-2027-1", campus: .huangjiahu)
        let map = WeekMap(week: 2, courses: courses)
        XCTAssertEqual(map.cells.count, 11)
        XCTAssertTrue(map.cells.contains(WeekMap.Cell(day: 5, row: 3)))
        XCTAssertFalse(map.cells.contains(WeekMap.Cell(day: 4, row: 3)))
        XCTAssertTrue(WeekMap(week: 3, courses: courses).cells.contains(WeekMap.Cell(day: 4, row: 3)))
        XCTAssertTrue(WeekMap(week: 25, courses: courses).cells.isEmpty)
        XCTAssertEqual(GridMetrics.rows(for: courses), 5)

        // The drawn phone: 400 points between the margins, five rows of 134 above the tab bar.
        let drawn = GridMetrics(space: CGSize(width: 400, height: 735), rows: 5, scale: 3)
        XCTAssertEqual(drawn.column, 49.33, accuracy: 0.01)
        XCTAssertEqual(drawn.gap, 2.33, accuracy: 0.01)
        XCTAssertEqual(drawn.row, 134)
        XCTAssertTrue(drawn.fits)
        XCTAssertEqual(drawn.frame(day: 7, start: 1, end: 2).maxX, 400, accuracy: 0.01)
        // A small phone scrolls instead of squeezing the rows.
        let small = GridMetrics(space: CGSize(width: 343, height: 480), rows: 5, scale: 2)
        XCTAssertEqual(small.row, 112)
        XCTAssertFalse(small.fits)

        let raw = try LocalCourse(name: "甲", day: 1, startSection: 1, endSection: 2, weeksRaw: "1-16周(双)",
                                  parsedWeeks: [2], campus: .huangjiahu, termId: "2026-2027-1")
        XCTAssertEqual(raw.weeksText, "1–16 周(双)")
        XCTAssertEqual(termFacts("2026-2027-1"), "2026-2027 · 第 1 学期")
        XCTAssertEqual(termFacts("未知学期"), "未知学期")
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-07T09:41:00+08:00"))
        XCTAssertEqual(syncTime(now.addingTimeInterval(-41 * 60), now: now), "今天 09:00")
        XCTAssertEqual(syncTime(now.addingTimeInterval(-24 * 3600), now: now), "9月6日 09:41")
    }

    func testPhysicalPageNumbers() {
        let url = URL(fileURLWithPath: "/test.pdf")
        for (page, expected) in [(nil, nil), (0, nil), (1, 0), (5, 4), (6, nil)] as [(Int?, Int?)] {
            let file = CurriculumReading(title: "示例", url: url, pdfPage: page)
            XCTAssertEqual(file.pageIndex(pageCount: 5), expected)
        }
    }

    func testAnonymousSessionPolicies() {
        for session in [AnonymousSession.food, AnonymousSession.media, AnonymousSession.curricula] {
            let config = session.configuration
            XCTAssertFalse(config.httpShouldSetCookies)
            XCTAssertNil(config.httpCookieStorage)
            XCTAssertNil(config.urlCredentialStorage)
            XCTAssertNil(config.urlCache)
            XCTAssertEqual(config.httpCookieAcceptPolicy, .never)
            XCTAssertEqual(config.requestCachePolicy, .reloadIgnoringLocalCacheData)
            XCTAssertEqual(config.httpAdditionalHeaders?["Cache-Control"] as? String, "no-store")
        }
        XCTAssertEqual(AnonymousSession.food.configuration.timeoutIntervalForResource, 8)
        XCTAssertEqual(AnonymousSession.media.configuration.timeoutIntervalForResource, 20)
    }

    @MainActor
    func testCurriculumStorageIntegrityAndOfflineReopen() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("Curricula")
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let storage = CurriculumStorage(directory: folder)
        let store = AppStore(now: Date(), isUITest: true, storage: storage)
        let hash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        let name = String(hash.prefix(24)) + ".pdf"
        let json = """
        {"\(name)":{"path":"仅供显示/示例.pdf","sha256":"\(hash)","bytes":3}}
        """
        let manifest = try JSONDecoder().decode(CurriculumManifest.self, from: Data(json.utf8))
        let spec = try CurriculumDownloadSpec(url: "/files/curricula/" + name, manifest: manifest)
        let temporary = root.appendingPathComponent("download")
        let valid = Data("abc".utf8)

        for (input, failure) in [("abd", CurriculumDownloadSpec.Failure.hashMismatch),
                                 ("abcd", .incorrectSize), ("ab", .incorrectSize)] {
            try Data(input.utf8).write(to: temporary)
            do {
                _ = try await storage.install(temporaryFile: temporary, for: spec)
                XCTFail("Tampered content accepted")
            } catch {
                XCTAssertEqual(error as? CurriculumDownloadSpec.Failure, failure)
            }
            XCTAssertFalse(manager.fileExists(atPath: temporary.path))
            XCTAssertTrue(try manager.contentsOfDirectory(atPath: folder.path).isEmpty)
        }

        try valid.write(to: temporary)
        let file = try await storage.install(temporaryFile: temporary, for: spec)
        XCTAssertEqual(file.lastPathComponent, hash + ".pdf")
        XCTAssertEqual(try Data(contentsOf: file), valid)
        XCTAssertEqual(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        let partial = folder.appendingPathComponent(".\(UUID().uuidString).partial")
        try Data("partial".utf8).write(to: partial)
        try Data("bad".utf8).write(to: temporary)
        do {
            _ = try await storage.install(temporaryFile: temporary, for: spec)
            XCTFail("Replaced a verified copy with corrupted content")
        } catch {
            XCTAssertEqual(error as? CurriculumDownloadSpec.Failure, .hashMismatch)
        }
        XCTAssertEqual(try Data(contentsOf: file), valid)
        let reopened = try await store.open(spec, allowDownload: false)
        XCTAssertEqual(reopened, file)
        await store.refreshSaved()
        XCTAssertFalse(manager.fileExists(atPath: partial.path))
        XCTAssertEqual(store.saved.map(\.bytes), [3])
        let report = await store.diagnostics.report()
        XCTAssertTrue(report.contains("verifyCurriculum"))
        XCTAssertFalse(report.contains(hash))
        XCTAssertFalse(report.contains("示例"))
        XCTAssertFalse(report.contains("downloadCurriculum"))

        try Data("bad".utf8).write(to: file)
        do {
            _ = try await store.open(spec, allowDownload: false)
            XCTFail("Reopened a modified file")
        } catch {
            XCTAssertEqual(error as? CurriculumDownloadSpec.Failure, .hashMismatch)
        }
        XCTAssertTrue(store.saved.isEmpty)
        try valid.write(to: temporary)
        _ = try await storage.install(temporaryFile: temporary, for: spec)
        try await storage.remove(spec.id)
        XCTAssertFalse(manager.fileExists(atPath: file.path))
        try valid.write(to: temporary)
        _ = try await storage.install(temporaryFile: temporary, for: spec)
        try await storage.removeAll()
        XCTAssertTrue(try manager.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}
