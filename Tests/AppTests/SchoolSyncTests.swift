import SchoolSession
import WikiContract
import WikiCore
import XCTest
@testable import WUSTWiki

/// Answers like the portal does: one form, an optional date label, and an HTML grid. All content is synthetic.
private actor Portal: HTTPTransport {
    static let fall = "2026-2027-1"
    static let spring = "2026-2027-2"
    static let earlier = "2025-2026-2"

    var terms = [Portal.fall, Portal.spring, Portal.earlier]
    /// The semester the portal marks as active.
    var selected: String? = Portal.fall
    /// Placed inside the form of the discovery page or of the submitted page.
    var firstExtra = ""
    var secondExtra = ""
    var week: Int? = 2
    var calendarStatus = 200
    var grid = Grid.lesson("合成数学")
    var echo: String?
    var gradeRows = [("2026-2027-1", "DEMO1", "合成成绩", "88", "2", "3.8")]
    var gradeStatus = 200
    var expired = false
    var holds: Step?
    private(set) var log: [String] = []
    private var received: CheckedContinuation<Void, Never>?
    private var paused: CheckedContinuation<Void, Never>?

    enum Step: Equatable { case discovery, schedule, grades }
    enum Grid {
        case lesson(String), empty, pending, partial, status(Int)
    }

    func update(_ edit: @Sendable (isolated Portal) -> Void) { edit(self) }

    func waitUntilHeld() async {
        if paused == nil { await withCheckedContinuation { received = $0 } }
    }

    func resume() {
        paused?.resume()
        paused = nil
    }

    private func hold(_ step: Step) async {
        guard holds == step else { return }
        holds = nil
        await withCheckedContinuation { continuation in
            paused = continuation
            received?.resume()
            received = nil
        }
    }

    private func form(_ shown: String?, extra: String) -> String {
        let options = terms.map { "<option value=\"\($0)\"\($0 == shown ? " selected" : "")>学期</option>" }.joined()
        return """
        <form id="Form1" method="post" action="/jsxsd/xskb/xskb_list.do"><input type="hidden" name="csrf" value="synthetic">
        <select name="xnxq01id">\(options)</select><select name="zc"><option value="">全部</option></select>
        <input type="hidden" name="kbjcmsid" value="demo">\(extra)</form>
        """
    }

    private func table() -> String {
        func row(_ first: String) -> String {
            "<tr><th>第一大节</th><td>\(first)</td>" + String(repeating: "<td><div class=\"kbcontent\">&nbsp;</div></td>", count: 6) + "</tr>"
        }
        let body = switch grid {
        case .lesson(let name): row("<div class=\"kbcontent\">\(name)<br><font title=\"周次(节次)\">1-16(周)[01-02节]</font></div>")
        case .pending: row("<div class=\"kbcontent\">合成实践<br><font title=\"周次(节次)\">另行通知(周)[待定节]</font></div>")
        case .partial: "<tr><th>第一大节</th><td>不完整</td></tr>"
        case .empty, .status: row("<div class=\"kbcontent\">&nbsp;</div>")
        }
        return "<table id=\"kbtable\"><tr><th></th>" + ["一", "二", "三", "四", "五", "六", "日"].map { "<th>星期\($0)</th>" }.joined()
            + "</tr>\(body)</table>"
    }

    func send(_ request: SchoolHTTPRequest) async throws -> SchoolHTTPResponse {
        if Task.isCancelled { throw CancellationError() }
        log.append(request.method + " " + request.url.lastPathComponent)
        if expired { return SchoolHTTPResponse(status: 401) }
        let body = String(decoding: request.body ?? Data(), as: UTF8.self)
        let text: String
        switch request.url.lastPathComponent {
        case "blankPage.jsp": text = ""
        case "xskb_list.do" where request.method == "GET":
            await hold(.discovery)
            text = form(selected, extra: firstExtra)
        case "main_index_loadkb.jsp":
            guard calendarStatus == 200 else { return SchoolHTTPResponse(status: calendarStatus) }
            text = week.map { "<li id='li_showWeek'>第 \($0) 周 / 20 周</li>" } ?? "<li id='li_showWeek'>暂未公布</li>"
        case "xskb_list.do":
            let requested = terms.first { body.contains("xnxq01id=\($0)") }
            await hold(.schedule)
            if case .status(let status) = grid { return SchoolHTTPResponse(status: status) }
            text = form(echo ?? requested, extra: secondExtra) + table()
        case "cjcx_query":
            text = """
            <form id="kscjQueryForm" method="post" action="/jsxsd/kscj/cjcx_list">
            <select name="kksj"><option value="">全部</option></select>
            <select name="kcxz"><option value="">全部</option></select><input name="kcmc">
            <select name="xsfs"><option value="all">全部</option></select>
            <input type="checkbox" name="sfxsbcxq" value="1"></form>
            """
        case "cjcx_list":
            await hold(.grades)
            guard gradeStatus == 200 else { return SchoolHTTPResponse(status: gradeStatus) }
            let rows = gradeRows.map { row in
                "<tr><td>\(row.0)</td><td>\(row.1)</td><td>\(row.2)</td><td>\(row.3)</td><td>\(row.4)</td><td>\(row.5)</td></tr>"
            }.joined()
            text = """
            <table id="dataList"><tr><th>开课学期</th><th>课程编号</th><th>课程名称</th><th>成绩</th><th>学分</th><th>绩点</th></tr>
            \(gradeRows.isEmpty ? "<tr><td colspan=\"6\">未查询到数据</td></tr>" : rows)</table>
            """
        default: throw SchoolSyncError.unsupportedPortalResponse
        }
        return SchoolHTTPResponse(body: Data(text.utf8))
    }
}

/// What a person sees, and what the next launch would see.
private struct Display: Equatable {
    let courses: [LocalCourse]
    let term: String
    let week: TeachingWeek
    let sync: Date?
    let terms: [SchoolSyncedTerm]

    @MainActor init(_ store: AppStore) {
        courses = store.courses
        term = store.termId
        week = store.teachingWeek
        sync = store.school.lastSync
        terms = store.school.terms
    }
}

/// The school's answers, the displayed timetable and the files as one system.
@MainActor
final class SchoolSyncTests: XCTestCase {
    private let repeated = "<input type=\"hidden\" name=\"jx0404id\" value=\"a\"><input type=\"hidden\" name=\"jx0404id\" value=\"b\">"
    private var folder = URL(fileURLWithPath: "/")

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func open(_ portal: Portal, _ credentials: any CredentialStore, day: String = "2026-09-07",
                      isUITest: Bool = true) async throws -> AppStore {
        let session = SchoolSessionActor(client: SchoolAuthClient(transport: portal, verification: AppSchoolVerification()),
                                         credentials: credentials)
        let store = AppStore(now: try XCTUnwrap(CampusCalendar.date(day)), isUITest: isUITest,
                             storage: CurriculumStorage(directory: folder.appendingPathComponent("curricula")),
                             persistence: LocalPersistence(directory: folder.appendingPathComponent("local")),
                             schoolSession: session)
        await store.loadLocalData()
        await store.restoreSchool()
        return store
    }

    private func signedIn(_ portal: Portal = Portal(), _ credentials: any CredentialStore = InMemoryCredentialStore(),
                          sync: Bool = true) async throws -> AppStore {
        let store = try await open(portal, credentials)
        let accepted = await store.loginSchool()
        XCTAssertTrue(accepted)
        if sync {
            await store.refreshSchoolTimetable(campus: .huangjiahu)
            XCTAssertNil(store.school.failure)
            XCTAssertEqual(store.school.timetable?.courses.count, 1)
        }
        return store
    }

    private func file(_ name: String) -> URL { folder.appendingPathComponent("local").appendingPathComponent(name) }

    private func names() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("local").path))
    }

    private func course(_ name: String, day: Int = 1, _ start: Int, _ end: Int, weeks: [Int]? = [2], id: UUID = UUID(),
                        term: String = Portal.fall, source: CourseSource = .manual) throws -> LocalCourse {
        try LocalCourse(id: id, name: name, day: day, startSection: start, endSection: end, weeksRaw: "合成周次",
                        parsedWeeks: weeks, campus: .huangjiahu, termId: term, source: source)
    }

    // MARK: The reported failure

    /// Repeated row metadata inside the form stopped every timetable while grades kept working.
    func testRepeatedHiddenFieldsNoLongerStopTheTimetable() async throws {
        for (first, second) in [(repeated, ""), ("", repeated), (repeated, repeated)] {
            let portal = Portal()
            await portal.update { $0.firstExtra = first; $0.secondExtra = second }
            let store = try await signedIn(portal)
            XCTAssertEqual(store.courses.map(\.name), ["合成数学"])
            XCTAssertEqual(store.teachingWeek, .week(2))
            await store.refreshSchoolGrades()
            XCTAssertEqual(store.school.grades?.entries.map(\.name), ["合成成绩"])
            let log = await portal.log
            XCTAssertEqual(log, ["GET blankPage.jsp", "GET xskb_list.do", "POST main_index_loadkb.jsp", "POST xskb_list.do",
                                 "GET cjcx_query", "POST cjcx_list"])
            await store.logoutSchool()
        }
    }

    // MARK: One generation

    /// A new term list that arrives with a bad timetable used to move the displayed week at once.
    func testEveryFailedStageLeavesTheDisplayAndTheFilesAlone() async throws {
        let portal = Portal()
        let credentials = InMemoryCredentialStore()
        let store = try await signedIn(portal, credentials)
        try await store.loadExampleSchedule(campus: .huangjiahu)
        try await store.saveCourse(course("手动", day: 2, 3, 4))
        let before = Display(store)
        let bytes = try Data(contentsOf: file("school-synced-schedule.json"))
        XCTAssertEqual(before.week, .week(2))

        let failures: [(@Sendable (isolated Portal) -> Void, SchoolSyncError)] = [
            ({ $0.firstExtra = "<input type=hidden name=csrf value=x>" }, .unsupportedPortalResponse),
            ({ $0.calendarStatus = 503 }, .networkFailure),
            ({ $0.calendarStatus = 429 }, .rateLimited),
            ({ $0.echo = Portal.spring }, .unsupportedPortalResponse),
            ({ $0.secondExtra = "<input type=hidden name=zc value=3>" }, .unsupportedPortalResponse),
            ({ $0.grid = .partial }, .parseFailure),
            ({ $0.grid = .status(503) }, .networkFailure),
            ({ $0.grid = .status(429) }, .rateLimited),
            ({ $0.grid = .empty }, .parseFailure),
            ({ $0.grid = .pending }, .parseFailure)
        ]
        for (index, (change, failure)) in failures.enumerated() {
            // The portal also moves its week and drops a semester, which must not leak out either.
            await portal.update {
                $0.week = 7
                $0.terms = [Portal.fall, Portal.spring]
                $0.firstExtra = ""
                $0.secondExtra = ""
                $0.calendarStatus = 200
                $0.echo = nil
                $0.grid = .lesson("新课程")
                change($0)
            }
            await store.refreshSchoolTimetable(termId: Portal.fall, campus: .huangjiahu)
            XCTAssertEqual(store.school.scheduleFailure, failure, "\(index)")
            XCTAssertTrue(store.school.scheduleMessage?.contains("已保留上次的课表") == true)
            XCTAssertEqual(Display(store), before, "\(index)")
            // Grades in between succeed, and neither hide the timetable's problem nor touch its rows.
            await store.refreshSchoolGrades()
            XCTAssertNotNil(store.school.grades)
            XCTAssertNil(store.school.gradeFailure)
            XCTAssertEqual(store.school.scheduleFailure, failure, "\(index)")
            XCTAssertEqual(Display(store), before, "\(index)")
            XCTAssertEqual(try Data(contentsOf: file("school-synced-schedule.json")), bytes)
            let reopened = try await open(portal, credentials)
            XCTAssertEqual(Display(reopened), before, "\(index)")
        }
        await portal.update { $0.grid = .lesson("新课程") }
        await store.refreshSchoolTimetable(termId: Portal.fall, campus: .huangjiahu)
        XCTAssertNil(store.school.failure)
        XCTAssertEqual(store.teachingWeek, .week(7))
        let after = try await open(portal, credentials)
        XCTAssertEqual(Display(after), Display(store))
    }

    func testAFailedWriteKeepsThePreviousGeneration() async throws {
        let portal = Portal()
        let credentials = InMemoryCredentialStore()
        let store = try await signedIn(portal, credentials)
        let before = Display(store)
        for name in ["school-synced-terms.json", "school-synced-schedule.json"] {
            // A directory in the place of the staged copy makes exactly that write fail.
            let obstacle = file(name + ".staged")
            try FileManager.default.createDirectory(at: obstacle.appendingPathComponent("x"), withIntermediateDirectories: true)
            await portal.update { $0.week = 9; $0.grid = .lesson("新课程") }
            // The writer clears its own leftovers, so the obstacle is put back for each attempt.
            await store.refreshSchoolTimetable(termId: Portal.fall, campus: .huangjiahu)
            XCTAssertEqual(store.school.scheduleFailure, .storageFailure, name)
            XCTAssertEqual(Display(store), before, name)
            try? FileManager.default.removeItem(at: obstacle)
            let reopened = try await open(portal, credentials)
            XCTAssertEqual(Display(reopened), before, name)
        }
        await store.refreshSchoolTimetable(termId: Portal.fall, campus: .huangjiahu)
        XCTAssertEqual(store.courses.map(\.name), ["新课程"])
        XCTAssertFalse(try names().contains { $0.hasSuffix(".staged") })
    }

    /// The dates are optional. Without them the earlier ones apply, and only to their own semester.
    func testMissingCalendarKeepsConfirmedDatesOfTheSameSemesterOnly() async throws {
        let portal = Portal()
        let store = try await signedIn(portal)
        XCTAssertFalse(store.school.calendarOutdated)
        await portal.update { $0.week = nil; $0.grid = .lesson("新课程") }
        await store.refreshSchoolTimetable(termId: Portal.fall, campus: .huangjiahu)
        XCTAssertNil(store.school.failure)
        XCTAssertTrue(store.school.calendarOutdated)
        XCTAssertEqual(store.courses.map(\.name), ["新课程"])
        XCTAssertEqual(store.teachingWeek, .week(2))
        await portal.update { $0.calendarStatus = 404 }
        await store.refreshSchoolTimetable(termId: Portal.fall, campus: .huangjiahu)
        XCTAssertNil(store.school.failure)
        XCTAssertEqual(store.teachingWeek, .week(2))
        let report = await store.diagnostics.report(outcome: .pending)
        XCTAssertTrue(report.contains("schoolTerms pending"))
        XCTAssertTrue(report.contains("status=404"))

        let other = Portal()
        await other.update { $0.week = nil }
        let fresh = try await signedIn(other)
        XCTAssertEqual(fresh.teachingWeek, .unconfirmed(termId: Portal.fall))
        XCTAssertEqual(fresh.scheduleStatus.absence, nil)
    }

    // MARK: What may replace what

    func testReplacementRules() throws {
        let rows = [try course("甲", 1, 2, source: .schoolSynced)]
        let waiting = [try course("乙", 1, 2, weeks: nil, source: .schoolSynced)]
        func table(_ term: String, _ rows: [LocalCourse]) -> SchoolSyncedTimetable {
            SchoolSyncedTimetable(termId: term, courses: rows)
        }
        func decide(_ new: SchoolSyncedTimetable, _ previous: SchoolSyncedTimetable?, explicit: Bool = true,
                    suggested: Bool = false, displayed: String = Portal.fall, local: Bool = false) -> SchoolReplacement {
            SchoolReplacement.decide(new, explicit: explicit, suggested: suggested, previous: previous,
                                     displayed: displayed, displayedHasCourses: local)
        }
        let full = table(Portal.fall, rows), empty = table(Portal.fall, []), pending = table(Portal.fall, waiting)
        let next = table(Portal.spring, rows)
        XCTAssertEqual(decide(full, nil), .commit(select: true))
        XCTAssertEqual(decide(full, full), .commit(select: true))
        XCTAssertEqual(decide(empty, nil), .commit(select: true))
        XCTAssertEqual(decide(empty, empty), .commit(select: true))
        XCTAssertEqual(decide(empty, full), .hold(.empty))
        XCTAssertEqual(decide(table(Portal.spring, []), full), .hold(.empty))
        XCTAssertEqual(decide(pending, full), .hold(.pendingOnly))
        XCTAssertEqual(decide(pending, pending), .commit(select: true))
        XCTAssertEqual(decide(next, full), .hold(.differentTerm))
        XCTAssertEqual(decide(next, full, explicit: false, suggested: true), .hold(.tentative))
        XCTAssertEqual(decide(next, full, explicit: false), .hold(.differentTerm))
        XCTAssertEqual(decide(next, empty), .commit(select: true))
        // Local rows stay in view unless the other semester clearly has something to show.
        XCTAssertEqual(decide(next, nil, local: true), .commit(select: true))
        XCTAssertEqual(decide(next, nil, explicit: false, suggested: true, local: true), .commit(select: false))
        XCTAssertEqual(decide(table(Portal.spring, []), nil, local: true), .commit(select: false))
        XCTAssertEqual(decide(table(Portal.spring, waiting), nil, local: true), .commit(select: false))
        // A guess without courses is no reason to leave the displayed semester.
        XCTAssertEqual(decide(table(Portal.spring, []), nil, explicit: false, suggested: true), .commit(select: false))
    }

    func testAnEmptyAnswerWaitsForADecision() async throws {
        let portal = Portal()
        let credentials = InMemoryCredentialStore()
        let store = try await signedIn(portal, credentials)
        let before = Display(store)
        await portal.update { $0.grid = .empty }
        await store.refreshSchoolTimetable(termId: Portal.fall, campus: .huangjiahu)
        XCTAssertEqual(store.school.proposal?.reason, .empty)
        XCTAssertEqual(Display(store), before)
        store.declineSchoolProposal()
        XCTAssertNil(store.school.proposal)
        XCTAssertNil(store.school.failure)
        XCTAssertEqual(Display(store), before)

        await store.refreshSchoolTimetable(termId: Portal.fall, campus: .huangjiahu)
        await store.acceptSchoolProposal()
        XCTAssertNil(store.school.proposal)
        XCTAssertNil(store.school.failure)
        XCTAssertTrue(store.courses.isEmpty)
        XCTAssertEqual(store.scheduleStatus.absence, .confirmedEmpty)
        XCTAssertNotNil(store.scheduleStatus.syncedAt)
        let reopened = try await open(portal, credentials)
        XCTAssertEqual(reopened.scheduleStatus.absence, .confirmedEmpty)
        // An empty timetable is worth no protection.
        await portal.update { $0.grid = .lesson("新课程") }
        await reopened.refreshSchoolTimetable(termId: Portal.fall, campus: .huangjiahu)
        XCTAssertNil(reopened.school.proposal)
        XCTAssertEqual(reopened.courses.map(\.name), ["新课程"])
    }

    func testAnotherSemesterReplacesTheSavedOneOnlyWhenAccepted() async throws {
        let portal = Portal()
        let credentials = InMemoryCredentialStore()
        let store = try await signedIn(portal, credentials)
        let before = Display(store)
        await portal.update { $0.grid = .lesson("春季课程") }
        await store.refreshSchoolTimetable(termId: Portal.spring, campus: .huangjiahu)
        XCTAssertEqual(store.school.proposal?.reason, .differentTerm)
        XCTAssertNil(store.school.failure)
        XCTAssertEqual(Display(store), before)
        let kept = try await open(portal, credentials)
        XCTAssertEqual(Display(kept), before)
        await store.acceptSchoolProposal()
        XCTAssertEqual(store.termId, Portal.spring)
        XCTAssertEqual(store.courses.map(\.name), ["春季课程"])
        // Today's week belongs to the active semester. The other one never inherits its dates.
        XCTAssertEqual(store.teachingWeek, .unconfirmed(termId: Portal.spring))
        let reopened = try await open(portal, credentials)
        XCTAssertEqual(Display(reopened), Display(store))
    }

    func testAGuessedSemesterNeverTakesOverTheDisplay() async throws {
        let portal = Portal()
        await portal.update { $0.selected = nil; $0.terms = [Portal.spring, Portal.earlier] }
        let store = try await open(portal, InMemoryCredentialStore())
        try await store.saveCourse(course("手动", 1, 2))
        await store.loginSchool()
        await store.refreshSchoolTimetable(campus: .huangjiahu)
        XCTAssertEqual(store.termId, Portal.fall)
        XCTAssertEqual(store.courses.map(\.name), ["手动"])
        XCTAssertFalse(store.school.terms.contains(where: \.isCurrent))
        if store.school.timetable != nil {
            XCTAssertEqual(store.scheduleStatus.savedTerm, store.school.timetable?.termId)
        } else {
            XCTAssertNotNil(store.school.unavailableTerm)
        }
    }

    func testAMissingSemesterOffersTheOthers() async throws {
        let portal = Portal()
        let store = try await signedIn(portal)
        let before = Display(store)
        await portal.update { $0.terms = [Portal.spring, Portal.earlier]; $0.selected = Portal.spring }
        await store.refreshSchoolTimetable(termId: Portal.fall, campus: .huangjiahu)
        XCTAssertEqual(store.school.unavailableTerm, Portal.fall)
        XCTAssertTrue(store.school.scheduleMessage?.contains(termTitle(Portal.fall)) == true)
        XCTAssertEqual(Display(store), before)
        // The saved semester stays a valid choice for the picker.
        XCTAssertEqual(store.school.choices, [Portal.spring, Portal.earlier, Portal.fall])
        XCTAssertTrue(store.termIDs.contains(Portal.fall))
        let posts = await portal.log.filter { $0 == "POST xskb_list.do" }.count
        XCTAssertEqual(posts, 1)
        // Learning the list alone changes nothing on screen.
        await store.fetchSchoolTerms()
        XCTAssertNil(store.school.failure)
        XCTAssertEqual(Display(store), before)
    }

    // MARK: Reading the empty screen

    func testEmptyScreensSayWhy() async throws {
        let portal = Portal()
        let store = try await signedIn(portal, sync: false)
        XCTAssertEqual(store.scheduleStatus.absence, .neverSynced)
        await portal.update { $0.grid = .empty }
        await store.refreshSchoolTimetable(campus: .huangjiahu)
        XCTAssertNil(store.school.failure)
        XCTAssertEqual(store.scheduleStatus.absence, .confirmedEmpty)

        await portal.update { $0.grid = .pending }
        await store.refreshSchoolTimetable(campus: .huangjiahu)
        XCTAssertNil(store.scheduleStatus.absence)
        XCTAssertEqual(store.scheduleStatus.pending.map(\.name), ["合成实践"])

        await portal.update { $0.grid = .lesson("合成数学") }
        await store.refreshSchoolTimetable(campus: .huangjiahu)
        try await store.selectTerm(Portal.spring, week1: nil)
        XCTAssertEqual(store.scheduleStatus.absence, .otherTerm(Portal.fall))
        XCTAssertNil(store.scheduleStatus.syncedAt)
        await store.showSavedSchoolTerm()
        XCTAssertEqual(store.termId, Portal.fall)
        XCTAssertEqual(store.courses.map(\.name), ["合成数学"])

        // A damaged local file hides its own rows only.
        try Data("{".utf8).write(to: file("courses.json"))
        await store.loadLocalData()
        XCTAssertTrue(store.scheduleStatus.localUnreadable)
        XCTAssertNil(store.scheduleStatus.absence)
        XCTAssertEqual(store.courses.map(\.name), ["合成数学"])
        await store.logoutSchool()
        XCTAssertEqual(store.scheduleStatus.absence, .unreadable)
        XCTAssertEqual(Set(ScheduleStatus.Absence.all.map(\.title)).count, 4)
    }

    // MARK: Expiry, logout and restore

    func testExpiryKeepsTheTimetableAndRemovesTheSession() async throws {
        let portal = Portal()
        let credentials = InMemoryCredentialStore()
        let store = try await signedIn(portal, credentials)
        await store.refreshSchoolGrades()
        let scope = try XCTUnwrap(store.school.scope)
        let before = Display(store)
        await portal.update { $0.expired = true }
        await store.refreshSchoolTimetable(termId: Portal.fall, campus: .huangjiahu)
        XCTAssertEqual(store.school.state, .expired(scope))
        XCTAssertEqual(store.school.sessionFailure, .sessionExpired)
        XCTAssertNil(store.school.scheduleFailure)
        XCTAssertNil(store.school.grades)
        XCTAssertNil(credentials.load(for: scope))
        XCTAssertEqual(Display(store), before)
        XCTAssertTrue(store.school.hasSavedCourses)
        // Without a live scope the buttons do nothing by themselves, so the settings offer a login instead.
        let count = await portal.log.count
        await store.refreshSchoolTimetable(termId: Portal.fall, campus: .huangjiahu)
        await store.refreshSchoolGrades()
        await store.fetchSchoolTerms()
        let later = await portal.log.count
        XCTAssertEqual(later, count)

        let reopened = try await open(portal, credentials)
        XCTAssertEqual(reopened.school.state, .expired(scope))
        XCTAssertEqual(Display(reopened), before)
        XCTAssertNil(reopened.school.grades)
        // The person agreed to clear it, and the next login fails. Nothing of the old account returns.
        let accepted = await reopened.loginSchool()
        XCTAssertFalse(accepted)
        XCTAssertEqual(reopened.school.state, .signedOut)
        XCTAssertTrue(reopened.courses.isEmpty)
        let last = try await open(portal, credentials)
        XCTAssertEqual(last.school.state, .signedOut)
        XCTAssertNil(last.school.timetable)
    }

    /// A credential that could not be erased must not open the old session after a relaunch.
    func testAnUnfinishedLogoutIsFinishedByTheNextLaunch() async throws {
        let stubborn = StubbornCredentials()
        let portal = Portal()
        let store = try await signedIn(portal, stubborn)
        let scope = try XCTUnwrap(store.school.scope)
        stubborn.refuses = true
        let removed = await store.logoutSchool()
        XCTAssertFalse(removed)
        XCTAssertNil(store.school.timetable)
        XCTAssertTrue(store.school.restorePending)
        XCTAssertNotNil(stubborn.memory.load(for: scope))
        XCTAssertTrue(try names().contains("school-revoked.json"))

        let locked = try await open(portal, stubborn)
        XCTAssertEqual(locked.school.state, .signedOut)
        XCTAssertNil(locked.school.timetable)
        XCTAssertTrue(locked.school.restorePending)
        stubborn.refuses = false
        await locked.retryLockedStorage()
        XCTAssertFalse(locked.school.restorePending)
        XCTAssertNil(stubborn.memory.load(for: scope))
        XCTAssertFalse(try names().contains { $0.hasPrefix("school-") })
        XCTAssertEqual(locked.school.state, .signedOut)
    }

    func testAnUnfinishedExpiryKeepsTheTimetableButNotTheSession() async throws {
        let stubborn = StubbornCredentials()
        let portal = Portal()
        let store = try await signedIn(portal, stubborn)
        let scope = try XCTUnwrap(store.school.scope)
        let before = Display(store)
        stubborn.refuses = true
        await portal.update { $0.expired = true }
        await store.refreshSchoolGrades()
        XCTAssertEqual(store.school.state, .expired(scope))
        XCTAssertEqual(store.school.sessionFailure, .storageFailure)
        XCTAssertNotNil(stubborn.memory.load(for: scope))
        await portal.update { $0.expired = false }
        let locked = try await open(portal, stubborn)
        XCTAssertNil(locked.school.scope, "A revoked session was accepted again")
        XCTAssertEqual(Display(locked), before)
        stubborn.refuses = false
        await locked.retryLockedStorage()
        XCTAssertEqual(locked.school.state, .expired(scope))
        XCTAssertEqual(locked.school.sessionFailure, .sessionExpired)
        XCTAssertNil(stubborn.memory.load(for: scope))
        XCTAssertEqual(Display(locked), before)
        XCTAssertFalse(try names().contains("school-revoked.json"))
    }

    func testALockedDeviceIsReadAgainAfterUnlocking() async throws {
        let stubborn = StubbornCredentials()
        let portal = Portal()
        let store = try await signedIn(portal, stubborn)
        let scope = try XCTUnwrap(store.school.scope)
        let before = Display(store)
        stubborn.locked = true
        let locked = try await open(portal, stubborn)
        XCTAssertNil(locked.school.scope)
        XCTAssertTrue(locked.school.restorePending)
        XCTAssertNotNil(stubborn.memory.load(for: scope), "A locked session was thrown away")
        if locked.courses.isEmpty { XCTAssertEqual(locked.scheduleStatus.absence, .unreadable) }
        stubborn.locked = false
        await locked.retryStorage()
        XCTAssertEqual(locked.school.scope, scope)
        XCTAssertFalse(locked.school.restorePending)
        XCTAssertNil(locked.school.failure)
        XCTAssertEqual(Display(locked), before)
    }

    // MARK: Grades

    /// Opening 成绩查询 waits only for the timetable request, not for its success.
    func testTimetableAndGradeProblemsStayApart() async throws {
        let portal = Portal()
        await portal.update { $0.grid = .partial }
        let store = try await signedIn(portal, sync: false)
        await store.refreshSchoolTimetable(campus: .huangjiahu)
        XCTAssertEqual(store.school.scheduleFailure, .parseFailure)
        XCTAssertNil(store.school.sessionFailure)
        XCTAssertNil(store.school.gradeFailure)
        await store.refreshSchoolGrades()
        XCTAssertEqual(store.school.grades?.entries.count, 1)
        let revision = store.school.gradeRevision
        await portal.update { $0.gradeStatus = 503; $0.grid = .lesson("合成数学") }
        await store.refreshSchoolGrades()
        XCTAssertEqual(store.school.gradeFailure, .networkFailure)
        XCTAssertTrue(store.school.gradeMessage?.contains("已保留上次的成绩") == true)
        XCTAssertEqual(store.school.grades?.entries.count, 1)
        XCTAssertEqual(store.school.gradeRevision, revision)
        await store.refreshSchoolTimetable(campus: .huangjiahu)
        XCTAssertNil(store.school.scheduleFailure)
        XCTAssertNil(store.scheduleNotice)
        XCTAssertEqual(store.school.gradeFailure, .networkFailure)
        // The page says that there are none. That is an answer, not a failure.
        await portal.update { $0.gradeStatus = 200; $0.gradeRows = [] }
        await store.refreshSchoolGrades()
        XCTAssertNil(store.school.gradeFailure)
        XCTAssertEqual(store.school.grades?.entries, [])
        XCTAssertNotEqual(store.school.gradeRevision, revision)
        XCTAssertFalse(try names().contains("grades.json"))
    }

    func testTiedGradesWaitForAChoice() throws {
        func grade(_ code: String, _ point: String, note: String = "") -> LocalGradeEntry {
            LocalGradeEntry(term: Portal.fall, code: code, name: code, credit: "2", point: point, note: note)
        }
        let low = grade("甲", "1"), high = grade("甲", "4"), other = grade("乙", "3")
        for rows in [[low, high, other], [other, high, low]] {
            var selection = GradeSelection()
            let open = GradeBook(rows, selection: selection)
            XCTAssertEqual(open.selectedIDs, [other.id])
            XCTAssertEqual(open.undecided, [low.id, high.id])
            XCTAssertEqual(open.undecidedCourses, 1)
            XCTAssertFalse(open.isCustom)
            selection.toggle(high, selected: false, summary: open.all)
            let chosen = GradeBook(rows, selection: selection)
            XCTAssertEqual(chosen.undecidedCourses, 0)
            XCTAssertEqual(chosen.selected?.gpa, Decimal(string: "3.5"))
            XCTAssertTrue(chosen.isCustom)
            // Only one of two tied attempts can count.
            selection.toggle(low, selected: false, summary: chosen.all)
            XCTAssertEqual(GradeBook(rows, selection: selection).selectedIDs, [low.id, other.id])
            XCTAssertEqual(GradeBook(rows, selection: selection).ordered.count, 3)
        }
    }

    func testLargestGradeListIsPreparedOnce() {
        let rows = (0..<4_096).map {
            LocalGradeEntry(term: Portal.fall, code: "C\($0 / 2)", name: "课程", credit: "2", point: "\($0 % 5)",
                            attemptType: $0 % 2 == 0 ? .regular : .retake)
        }
        let time = ContinuousClock().measure {
            XCTAssertEqual(GradeBook(rows, selection: GradeSelection()).selectedIDs.count, 2_048)
        }
        XCTAssertLessThan(time, .seconds(5))
    }

    // MARK: Editing beside a sync

    func testEditsKeepTheirSemesterAndRefuseStaleRows() async throws {
        let store = try await signedIn()
        let row = try course("手动", day: 3, 1, 2)
        try await store.saveCourse(row)
        let first = try course("第一次修改", day: 3, 1, 2, id: row.id)
        try await store.saveCourse(first, replacing: row)
        do {
            try await store.saveCourse(course("第二次修改", day: 3, 3, 4, id: row.id), replacing: row)
            XCTFail("A stale editor overwrote a newer row")
        } catch { XCTAssertEqual(error as? LocalPersistence.Problem, .staleCourse) }
        XCTAssertEqual(store.manualCourses, [first])
        XCTAssertFalse(store.isObsolete([first]))
        XCTAssertTrue(store.isObsolete([row]))
        // The semester changes while the form is open. The course stays where it was.
        try await store.selectTerm(Portal.spring, week1: nil)
        XCTAssertTrue(store.isObsolete([first]))
        try await store.saveCourse(course("改名", day: 3, 1, 2, id: row.id), replacing: first)
        XCTAssertTrue(store.manualCourses.isEmpty)
        XCTAssertEqual(store.local.courses.rows.map(\.termId), [Portal.fall])
        try await store.deleteCourse(row.id)
        do {
            try await store.saveCourse(first, replacing: first)
            XCTFail("A deleted course came back")
        } catch { XCTAssertEqual(error as? LocalPersistence.Problem, .staleCourse) }
    }

    func testImportPreviewExpiresWithTheTimetableItWasCheckedAgainst() async throws {
        let portal = Portal()
        let store = try await signedIn(portal)
        let input = Data("""
        {"version":1,"result":{"provider":"wust","lessons":[{"name":"导入课","day":1,"sections":"1-2","weeks":"1-6周"}]}}
        """.utf8)
        let preview = try await store.importPreview(input, campus: .huangjiahu)
        XCTAssertEqual(preview.conflictCount, 1, "The school course at the same time was not counted")
        XCTAssertTrue(store.isCurrent(preview))
        await portal.update { $0.grid = .lesson("新课程") }
        await store.refreshSchoolTimetable(termId: Portal.fall, campus: .huangjiahu)
        XCTAssertFalse(store.isCurrent(preview))
        do {
            try await store.applyImport(preview)
            XCTFail("A stale preview was applied")
        } catch { XCTAssertEqual(error as? LocalPersistence.Problem, .stalePreview) }
        XCTAssertTrue(store.manualCourses.isEmpty)
        let again = try await store.importPreview(input, campus: .huangjiahu)
        try await store.applyImport(again)
        XCTAssertEqual(store.manualCourses.map(\.source), [.imported])
        let text = String(decoding: try Data(contentsOf: file("courses.json")), as: UTF8.self)
        XCTAssertFalse(text.contains("新课程"))
    }

    func testAnExportFileDescribesItself() throws {
        let row = try course("手动", 1, 2)
        let bundle = ScheduleExportBundle(exportedAtISO8601: "2026-09-07T00:00:00Z", termId: Portal.fall,
                                          campus: .qingshan, courses: [row])
        let export = try ScheduleExportFile(bundle)
        XCTAssertEqual(export.bundle, bundle)
        XCTAssertEqual(try JSONDecoder().decode(ScheduleExportBundle.self, from: ScheduleFiles.read(export.url)), export.bundle)
    }

    func testLateAnswersReachNeitherAnotherAccountNorACancelledLogin() async throws {
        let portal = Portal()
        let credentials = InMemoryCredentialStore()
        let store = try await signedIn(portal, credentials)
        let old = try XCTUnwrap(store.school.scope)
        await portal.update { $0.holds = .grades }
        let grades = Task { await store.refreshSchoolGrades() }
        await portal.waitUntilHeld()
        await store.logoutSchool()
        await store.loginSchool()
        await portal.resume()
        await grades.value
        XCTAssertNotEqual(store.school.scope, old)
        XCTAssertNil(store.school.grades)
        XCTAssertTrue(store.courses.isEmpty)
        // Cancelled while the previous account is being removed, so no new login starts.
        let count = await portal.log.count
        let login = Task { await store.loginSchool() }
        login.cancel()
        let accepted = await login.value
        XCTAssertFalse(accepted)
        XCTAssertEqual(store.school.state, .signedOut)
        let later = await portal.log.count
        XCTAssertEqual(later, count)
        XCTAssertFalse(store.school.busy)
    }

    // MARK: Presentation

    func testTheViewedWeekIsNamedHonestly() throws {
        let taught = try course("甲", 1, 2, weeks: [2, 3])
        let current = ViewedWeek(number: 2, current: 2)
        XCTAssertEqual(current.title, "本周")
        XCTAssertEqual(current.note(taught), "本周")
        XCTAssertEqual(ViewedWeek(number: 5, current: 5).note(taught), "非本周")
        XCTAssertEqual(ViewedWeek(number: 3, current: 2).title, "第 3 周")
        XCTAssertEqual(ViewedWeek(number: 3, current: 2).note(taught), "第 3 周有课")
        XCTAssertEqual(ViewedWeek(number: 4, current: 2).note(taught), "第 4 周无课")
        XCTAssertEqual(ViewedWeek(number: 3, current: nil).note(taught), "第 3 周有课")
        XCTAssertNil(current.note(try course("乙", 1, 2, weeks: nil)))
    }

    func testLateLessonsAndOverlapsStayVisible() throws {
        let store = AppStore(now: Date(), isUITest: true)
        let evening = try course("晚课", 11, 12)
        let day = try course("日课", 1, 2, weeks: [2, 3])
        let map = WeekMap(week: 2, courses: [evening, day])
        XCTAssertEqual(map.rows, 6)
        XCTAssertTrue(map.hasLateLessons)
        XCTAssertTrue(map.cells.contains(WeekMap.Cell(day: 1, row: 6)))
        // The scale is the same for every week, and an ordinary semester keeps five rows.
        XCTAssertEqual(WeekMap(week: 3, courses: [evening, day]).rows, 6)
        XCTAssertFalse(WeekMap(week: 3, courses: [evening, day]).hasLateLessons)
        XCTAssertEqual(WeekMap(week: 2, courses: [day]).rows, 5)

        // Three starts, two of them at once. Both are named before anything is expanded.
        let rows = [try course("长课", 1, 4), try course("重叠课", 3, 4), try course("下午课", 5, 6), evening]
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-07T10:30:00+08:00"))
        let digest = DayDigest(TodayAgendaEngine.lessons(courses: rows, week: 2, day: 1,
                                                         campusTimes: store.times(.huangjiahu), now: now))
        XCTAssertTrue(digest.folds)
        XCTAssertEqual(digest.compact.map(\.course.name), ["长课", "重叠课"])
        XCTAssertNil(digest.lessons.last?.clockRange)
        XCTAssertEqual(digest.lessons.last?.course.sectionsText, "第 11–12 节")
    }

    func testOnlyFictionalRowsAreLabelledBesideRealOnes() async throws {
        let store = try await signedIn()
        XCTAssertFalse(store.hasExamples)
        let examples = AcademicExamples.courses(termId: store.termId, campus: .huangjiahu)
        try await store.loadExampleSchedule(campus: .huangjiahu)
        XCTAssertTrue(store.manualCourses.isEmpty, "Examples are for an empty timetable")
        await store.logoutSchool()
        try await store.loadExampleSchedule(campus: .huangjiahu)
        XCTAssertEqual(store.courses.count, examples.count)
        XCTAssertTrue(store.labelledExamples(store.courses).isEmpty)
        let real = try course("真实课", day: 1, 9, 10)
        try await store.saveCourse(real)
        XCTAssertEqual(store.labelledExamples(store.courses).count, examples.count)
        XCTAssertFalse(store.labelledExamples(store.courses).contains(real.rowID))
        // A school row that shares an example's UUID is still a real course.
        let example = try XCTUnwrap(store.courses.first(where: store.isExample))
        XCTAssertFalse(store.isExample(try course("教务课", 1, 2, id: example.id, source: .schoolSynced)))
        try await store.removeExampleSchedule()
        XCTAssertEqual(store.courses, [real])
    }

    // MARK: Diagnostics

    func testOneAttemptIsTraceableWithoutRevealingAnything() async throws {
        let portal = Portal()
        let store = try await open(portal, InMemoryCredentialStore(), isUITest: false)
        await store.loginSchool()
        await store.diagnostics.clear()
        await portal.update {
            $0.firstExtra = "<input type=hidden name=csrf value=SECRET_FIELD>"
            $0.gradeRows = [("2026-2027-1", "SECRET_CODE", "机密课程", "59", "2", "1.7")]
        }
        await store.refreshSchoolTimetable(termId: Portal.fall, campus: .huangjiahu)
        await store.refreshSchoolGrades()
        await portal.update { $0.firstExtra = "" }
        await store.refreshSchoolTimetable(termId: Portal.fall, campus: .huangjiahu)
        let entries = await store.diagnostics.entries()
        let attempts = Dictionary(grouping: entries, by: \.requestId)
        XCTAssertEqual(attempts.count, 3)
        XCTAssertFalse(attempts.keys.contains(AppStore.testRequestID))
        XCTAssertEqual(entries.map(\.action), [.schoolTerms, .schoolSchedule, .schoolGrades, .schoolTerms, .schoolSchedule])
        XCTAssertEqual(entries[1].schoolSync?.stage, .scheduleTemplate)
        XCTAssertEqual(entries[1].schoolSync?.reason, .repeatedHidden)
        XCTAssertEqual(entries[4].schoolSync?.stage, .persist)
        XCTAssertEqual(Set(entries.prefix(2).map(\.requestId)).count, 1)
        XCTAssertTrue(entries.allSatisfy { $0.durationMs >= 0 })
        let report = await store.diagnostics.report()
        let scope = try XCTUnwrap(store.school.scope)
        for secret in ["SECRET", "机密", "合成", "2026-2027", "csrf", "xskb", "wust.edu.cn", "http", "JSESSIONID", "count",
                       scope.id.uuidString, "学期"] {
            XCTAssertFalse(report.contains(secret), secret)
        }
        await store.logoutSchool()
    }
}

private extension ScheduleStatus.Absence {
    static let all: [Self] = [.neverSynced, .confirmedEmpty, .otherTerm("2026-2027-1"), .unreadable]
}

/// A Keychain that is locked, or that refuses to delete.
private final class StubbornCredentials: CredentialStore, @unchecked Sendable {
    let memory = InMemoryCredentialStore()
    var refuses = false
    var locked = false

    func load(for scope: SchoolAccountScope) throws -> Data? {
        if locked { throw SchoolSyncError.storageFailure }
        return memory.load(for: scope)
    }

    func save(_ session: Data, for scope: SchoolAccountScope) throws { memory.save(session, for: scope) }

    func clear(for scope: SchoolAccountScope) throws {
        if refuses { throw SchoolSyncError.storageFailure }
        memory.clear(for: scope)
    }
}
