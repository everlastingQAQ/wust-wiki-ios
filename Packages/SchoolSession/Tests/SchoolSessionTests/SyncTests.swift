import Foundation
import WikiContract
import WikiCore
import XCTest
@testable import SchoolSession

private typealias Entry = DiagnosticsEntry.SchoolSync

/// The refresh as one transaction: discovery, optional dates, submission and proof.
final class SyncTests: XCTestCase, @unchecked Sendable {
    private let term = "2026-2027-1"
    private let spring = "2026-2027-2"
    private let week = "<li id=li_showWeek>第2周/20周</li>"
    private let rows = "<input type=hidden name=jx0404id value=first><input type=hidden name=jx0404id value=second></form>"

    private func page(_ changes: (String, String)...) -> String {
        changes.reduce(fixture("timetable")) { page, change in
            XCTAssertTrue(page.contains(change.0), change.0)
            return page.replacingOccurrences(of: change.0, with: change.1)
        }
    }

    private func document(_ source: String) throws -> PortalHTML { try PortalHTML.parse(source) }

    private func signedIn(_ steps: [SchoolHTTPResponse],
                          store: InMemoryCredentialStore = InMemoryCredentialStore()) async throws
        -> (SchoolSessionActor, MockHTTPTransport, SchoolAccountScope) {
        let network = MockHTTPTransport([.page("")] + steps)
        let actor = session(network, store: store)
        return (actor, network, try await actor.loginInteractively())
    }

    private func schedule(_ actor: SchoolSessionActor, _ id: String? = nil, on day: String = "2026-09-07",
                          trace: SchoolSyncTrace? = nil) async throws -> SchoolScheduleSync {
        try await actor.fetchSchedule(termId: id, on: XCTUnwrap(CampusCalendar.date(day)), trace: trace)
    }

    // MARK: The reported failure

    func testRepeatedRowMetadataPassesDiscoverySubmissionAndProof() async throws {
        let repeated = page(("</form>", rows))
        for steps in [[repeated, fixture("timetable")], [fixture("timetable"), repeated], [repeated, repeated]] {
            let (actor, network, scope) = try await signedIn([.page(steps[0]), .page(week), .page(steps[1]),
                                                              .page(fixture("grade-query")), .page(fixture("grades"))])
            let result = try await schedule(actor)
            XCTAssertEqual(result.timetable?.courses.count, 5)
            XCTAssertEqual(result.selection, .confirmed)
            let grades = try await actor.fetchGrades(scope: scope)
            XCTAssertEqual(grades.entries.count, 5)
            let requests = await network.requests
            // One discovery, one date label, one submission.
            XCTAssertEqual(requests.dropFirst().prefix(3).map(\.url),
                           [SchoolEndpoints.timetable, SchoolEndpoints.calendar, SchoolEndpoints.timetable])
            XCTAssertEqual(requests.map(\.method), ["GET", "GET", "POST", "POST", "GET", "POST"])
            let submission = requests[3]
            XCTAssertEqual(submission.headers["Referer"], SchoolEndpoints.timetable.absoluteString)
            XCTAssertEqual(submission.headers["Origin"], "https://bkjx.wust.edu.cn")
            XCTAssertEqual(submission.headers["Content-Type"], "application/x-www-form-urlencoded; charset=UTF-8")
            XCTAssertEqual(submission.headers["Cookie"], "JSESSIONID=FAKE_SECRET_COOKIE_12345")
            let body = String(decoding: try XCTUnwrap(submission.body), as: UTF8.self)
            XCTAssertEqual(body, "csrf=synthetic%26value&xnxq01id=2026-2027-1&zc=&kbjcmsid=demo"
                           + (steps[0] == repeated ? "&jx0404id=first&jx0404id=second" : ""))
        }
    }

    func testSubmissionKeepsBrowserOrderAndIgnoresInactiveControls() throws {
        let source = page(("<select name=\"xnxq01id\">", "<input type=hidden name=row value='甲'><select name=\"xnxq01id\">"),
                          ("</form>", """
                          <input type=hidden name=row value=2><input type=hidden id=onlyID value=x>
                          <input type=hidden name=csrf value=no disabled><input name=q value=text>
                          <input type=checkbox name=c value=1><input type=checkbox name=c value=2 checked>
                          <input type=password name=p value=never><input type=submit name=go value=never>
                          <select name=empty><option disabled>x</option></select><textarea name=memo>a b</textarea>
                          </form><input type=hidden name=csrf value=outside><input type=hidden name=zc value=9>
                          """))
        let request = try SchoolParsers.timetableRequest(document(source), termId: spring)
        XCTAssertEqual(request.template, "demo")
        XCTAssertEqual(request.fields.map { "\($0.name)=\($0.value)" },
                       ["csrf=synthetic&value", "row=甲", "xnxq01id=2026-2027-2", "zc=", "kbjcmsid=demo", "row=2",
                        "q=text", "c=2", "memo=a b"])
        XCTAssertEqual(String(decoding: try XCTUnwrap(SchoolHTTPRequest(url: SchoolEndpoints.timetable,
            fields: [.init(name: "row", value: "甲"), .init(name: "row", value: "a b")]).body), as: UTF8.self),
            "row=%E7%94%B2&row=a%20b")
    }

    func testUnsafeOrAmbiguousTimetableFormsAreRejected() async throws {
        let form = "<form action=\"/jsxsd/xskb/xskb_list.do\" id=\"Form1\" method=\"POST\">"
        let cases: [(String, Entry.Reason)] = [
            (page(("</form>", "<input type=hidden name=csrf value=other></form>")), .repeatedHidden),
            (page(("</form>", "<input type=hidden name=_TOKEN value=1><input type=hidden name=_token value=2></form>")), .repeatedHidden),
            (page(("</form>", "<input type=hidden name=zc value=3></form>")), .repeatedHidden),
            (page(("</form>", "<input type=hidden name=kbjcmsid value=other></form>")), .repeatedHidden),
            (page(("<option value=\"\">全部", "<option selected value=1>一</option><option selected value=\"\">全部")), .ambiguousSelect),
            (page(("method=\"POST\"", "method=get")), .methodOrAction),
            (page((" method=\"POST\"", "")), .methodOrAction),
            (page((form, form.replacingOccurrences(of: "/jsxsd/xskb/xskb_list.do", with: "https://other.invalid/jsxsd/xskb/xskb_list.do"))), .methodOrAction),
            (page((form, form.replacingOccurrences(of: "xskb_list.do", with: "xskb_delete.do"))), .methodOrAction),
            (page(("<option value=\"demo\">本科</option>", "<option value=\"\">请选择</option>")), .absentTemplate),
            (page(("<select name=\"kbjcmsid\"><option value=\"demo\">本科</option></select>", "")), .absentTemplate)
        ]
        for (source, reason) in cases {
            let (actor, network, scope) = try await signedIn([.page(source), .page(week)])
            let trace = SchoolSyncTrace()
            await expectFailure(.unsupportedPortalResponse) { _ = try await self.schedule(actor, trace: trace) }
            let entry = trace.failure(.unsupportedPortalResponse)
            XCTAssertEqual(entry.stage, .scheduleTemplate)
            XCTAssertEqual(entry.reason, reason)
            let requests = await network.requests
            XCTAssertEqual(requests.count, 3, "An unsafe form was submitted")
            let state = await actor.state
            XCTAssertEqual(state, .authenticated(scope))
        }
        // Two semesters marked at once, or two semester controls, never reach a choice.
        for source in [page(("<option value=\"2026-2027-2\">", "<option selected value=\"2026-2027-2\">")),
                       page(("</form>", "<input type=hidden name=xnxq01id value=2026-2027-1></form>"))] {
            XCTAssertThrowsError(try SchoolParsers.terms(source)) {
                XCTAssertEqual($0 as? SchoolSyncError, .unsupportedPortalResponse)
            }
        }
    }

    func testReturnedPageMustDescribeTheRequestedTermTemplateAndAllWeeks() async throws {
        let mismatches = [
            page(("<option value=\"\">全部</option><option value=\"1\">", "<option value=\"\">全部</option><option selected value=\"1\">")),
            page(("<select name=\"zc\"><option value=\"\">全部</option><option value=\"1\">第1周</option></select>", "")),
            page(("value=\"demo\"", "value=\"another\"")),
            page(("<select name=\"xnxq01id\">", "<select disabled name=\"xnxq01id\">")),
            page(("</form>", "<input type=hidden name=kbjcmsid value=demo></form>"))
        ]
        for source in mismatches {
            let (actor, _, _) = try await signedIn([.page(fixture("timetable")), .page(week), .page(source)])
            let trace = SchoolSyncTrace()
            await expectFailure(.unsupportedPortalResponse) { _ = try await self.schedule(actor, trace: trace) }
            XCTAssertEqual(trace.failure(.unsupportedPortalResponse).stage, .scheduleEcho)
            XCTAssertEqual(trace.failure(.unsupportedPortalResponse).reason, .mismatchedEcho)
        }
        let (actor, _, _) = try await signedIn([.page(fixture("timetable")), .page(week), .page(fixture("timetable"))])
        await expectFailure(.unsupportedPortalResponse) { _ = try await self.schedule(actor, self.spring) }
    }

    // MARK: Semester choice

    func testSemesterSelectionIsReadWithoutGuessing() throws {
        func read(_ options: String) throws -> SchoolParsers.TermList {
            try SchoolParsers.terms(in: document("<form id=Form1><select id=other name=xnxq01id>\(options)</select></form>"))
        }
        let explicit = try read("<option value=2026-2027-2>春<option value=2026-2027-1 selected>秋")
        XCTAssertEqual(explicit.selection, .confirmed)
        XCTAssertEqual(explicit.terms.first(where: \.isCurrent)?.id, term)
        let springFirst = try read("<option value=2026-2027-2>春<option value=2026-2027-1>秋")
        XCTAssertEqual(springFirst.selection, .suggested)
        XCTAssertEqual(springFirst.terms.first(where: \.isCurrent)?.id, spring)
        let textOnly = try read("<option disabled value=2027-2028-1>x<option selected> 2026-2027-1 ")
        XCTAssertEqual(textOnly.terms.map(\.id), [term])
        XCTAssertEqual(textOnly.selection, .confirmed)
        for blank in ["<option value=''>请选择", "<option value='' selected>请选择"] {
            let placeholder = try read(blank + "<option value=2026-2027-1>二〇二六年秋")
            XCTAssertEqual(placeholder.selection, .none)
            XCTAssertEqual(placeholder.terms, [SchoolSyncedTerm(id: term)])
        }
        let historical = try read("<option value=2026-2027-1 selected>秋<option value=2019-2020-3>小学期<option value=旧数据>旧")
        XCTAssertEqual(historical.terms.map(\.id), [term])
        XCTAssertThrowsError(try read("<option value=2026-2027-3 selected>短<option value=2026-2027-1>秋"))
        XCTAssertThrowsError(try read("<option value=旧数据>旧"))
        XCTAssertThrowsError(try read("<option value=2026-2027-1>秋<option value=2026-2027-1>秋"))
        XCTAssertThrowsError(try SchoolParsers.terms("<form id=Form1></form>"))
    }

    func testSuggestedSemesterNeverReceivesTodaysDates() async throws {
        let source = page(("<option selected=\"selected\" value=\"2026-2027-1\">", "<option value=\"2026-2027-1\">"))
        let echo = source.replacingOccurrences(of: "<option value=\"2026-2027-2\">", with: "<option selected value=\"2026-2027-2\">")
        let (actor, _, _) = try await signedIn([.page(source), .page("<li id=li_showWeek>第18周/20周</li>"), .page(echo)])
        let result = try await schedule(actor, on: "2026-12-31")
        XCTAssertEqual(result.selection, .suggested)
        XCTAssertEqual(result.timetable?.termId, spring)
        XCTAssertFalse(result.calendarConfirmed)
        XCTAssertTrue(result.terms.allSatisfy { $0.week1Monday == nil })
    }

    func testMissingSemesterReturnsChoicesWithoutSubmitting() async throws {
        let blank = page(("<option value=\"2026-2027-2\">春季</option>", "<option value=\"\">请选择</option>"),
                         ("<option selected=\"selected\" ", "<option "))
        let (actor, network, _) = try await signedIn([.page(fixture("timetable")), .page(week), .page(blank), .page(week)])
        let absent = try await schedule(actor, "2025-2026-1")
        XCTAssertNil(absent.timetable)
        XCTAssertEqual(absent.terms.map(\.id), [spring, term])
        let unnamed = try await schedule(actor)
        XCTAssertNil(unnamed.timetable)
        XCTAssertEqual(unnamed.selection, .none)
        let requests = await network.requests
        XCTAssertFalse(requests.contains { $0.url == SchoolEndpoints.timetable && $0.method == "POST" })
        await expectFailure(.parseFailure) { _ = try await self.schedule(actor, "2026-2027-3") }
    }

    // MARK: Dates

    func testWeekLabelAnchorsOnlyItsOwnSemester() async throws {
        let label = "<li id=li_showWeek>第18周/20周</li>"
        let (actor, _, _) = try await signedIn([.page(fixture("timetable")), .page(label), .page(page(
            ("<option selected=\"selected\" ", "<option "), ("<option value=\"2026-2027-2\">", "<option selected value=\"2026-2027-2\">")))])
        // Requesting spring in December still attaches the label to the autumn the page marks active.
        let result = try await schedule(actor, spring, on: "2026-12-31")
        XCTAssertEqual(result.timetable?.termId, spring)
        XCTAssertTrue(result.calendarConfirmed)
        XCTAssertNil(result.terms.first { $0.id == spring }?.week1Monday)
        XCTAssertEqual(result.terms.first { $0.id == term }?.week1Monday, "2026-08-31")
        XCTAssertEqual(result.terms.first { $0.id == term }?.endExclusive, "2027-01-18")
        for (day, monday) in [("2026-09-13", "2026-08-31"), ("2026-09-14", "2026-09-07")] {
            let date = try XCTUnwrap(CampusCalendar.date(day))
            XCTAssertEqual(try SchoolParsers.calendar(week, termId: term, on: date).week1Monday, monday)
        }
    }

    func testQuotedAndEscapedWeekSetters() throws {
        let date = try XCTUnwrap(CampusCalendar.date("2026-12-31"))
        for script in [
            ##"$("#li_showWeek").html("<span class=\"main_text\">第18周</span>/20周")"##,
            ##"jQuery ( '#li_showWeek' ) . html ( '<b class="x">第18周<\/b>/20周' );"##,
            ##"$('#li_showWeek').html("\u7b2c18\u5468/20\x20周");"##,
            ##"$("#li_showWeek").html('第' + "18" + '周/20周');"##
        ] {
            let result = try SchoolParsers.calendar("<script>\(script)</script>", termId: term, on: date)
            XCTAssertEqual(result.week1Monday, "2026-08-31", script)
        }
        for script in [##"$("#li_showWeek").html("第" + week + "周/20周")"##, ##"$("#other").html("第18周/20周")"##,
                       ##"$("#li_showWeek").html("第0周/20周")"##, ##"$("#li_showWeek").html("第26周/26周")"##,
                       ##"$("#li_showWeek").html("第1周/20周");$("#li_showWeek").html("第2周/20周")"##,
                       "$(\"#li_showWeek\").html(\"第18周/20周" + String(repeating: " ", count: 5_000) + "\")"] {
            XCTAssertThrowsError(try SchoolParsers.calendar("<script>\(script)</script>", termId: term, on: date), script)
        }
    }

    func testBrokenDateLabelIsAWarning() async throws {
        let cases: [(SchoolHTTPResponse, Entry.Stage, Entry.Reason, Int?)] = [
            (.init(status: 404), .calendarHTTP, .status, 404), (.init(status: 500), .calendarHTTP, .status, 500),
            (.redirect("/jsxsd/framework/xsMain_new.jsp"), .calendarHTTP, .redirect, 302),
            (.init(body: Data([0xbd, 0xcc])), .calendarHTTP, .unreadable, 200),
            (.page("<p>寒假愉快，第二课堂照常</p>"), .calendarParse, .missingWeek, nil),
            (.page("<p>第</p><li id=li_showWeek></li>"), .calendarParse, .missingWeek, nil),
            (.page("<li id=li_showWeek>第0周/20周</li>"), .calendarParse, .invalidWeek, nil),
            (.page("<li id=li_showWeek>第26周/26周</li>"), .calendarParse, .invalidWeek, nil),
            (.page("{\"unexpected\":1}"), .calendarParse, .unreadable, nil)
        ]
        for (response, stage, reason, status) in cases {
            let (actor, _, _) = try await signedIn([.page(fixture("timetable")), response, .page(fixture("timetable"))])
            let trace = SchoolSyncTrace()
            let result = try await schedule(actor, trace: trace)
            XCTAssertEqual(result.timetable?.courses.count, 5)
            XCTAssertFalse(result.calendarConfirmed)
            XCTAssertTrue(result.terms.allSatisfy { $0.week1Monday == nil })
            XCTAssertEqual(trace.warning?.stage, stage)
            XCTAssertEqual(trace.warning?.reason, reason)
            XCTAssertEqual(trace.warning?.httpStatus, status)
            XCTAssertNil(trace.success(.persist).reason)
        }
    }

    func testDateRequestStillHonoursExpiryThrottlingMaintenanceAndTrust() async throws {
        let cases: [(SchoolHTTPResponse, SchoolSyncError, Entry.Reason)] = [
            (.init(status: 401), .sessionExpired, .expired), (.init(status: 403), .sessionExpired, .expired),
            (.redirect("https://auth.wust.edu.cn/authserver/login"), .sessionExpired, .expired),
            (.init(status: 429), .rateLimited, .rateLimited), (.init(status: 503), .networkFailure, .maintenance),
            (.page("<title>系统维护中</title>"), .serviceUnavailable, .maintenance)
        ]
        for (response, failure, reason) in cases {
            let (actor, network, _) = try await signedIn([.page(fixture("timetable")), response, .page(fixture("timetable"))])
            let trace = SchoolSyncTrace()
            await expectFailure(failure) { _ = try await self.schedule(actor, trace: trace) }
            XCTAssertEqual(trace.failure(failure).stage, .calendarHTTP)
            XCTAssertEqual(trace.failure(failure).reason, reason)
            XCTAssertNil(trace.warning)
            let requests = await network.requests
            XCTAssertEqual(requests.count, 3)
        }
        for (failure, expected) in [(SchoolSyncError.networkFailure, SchoolSyncError.networkFailure),
                                     (.unsupportedPortalResponse, .unsupportedPortalResponse), (.cancelled, .cancelled)] {
            let network = MockHTTPTransport { request, _ in
                if request.url == SchoolEndpoints.calendar { throw failure }
                return .page(request.url == SchoolEndpoints.timetable ? fixture("timetable") : "")
            }
            let actor = session(network)
            try await actor.loginInteractively()
            await expectFailure(expected) { _ = try await self.schedule(actor) }
        }
    }

    // MARK: Grid

    private func grid(_ cell: String, note: String = "离线合成") throws -> SchoolSyncedTimetable {
        let blank = "<td><div class=kbcontent>&#160;</div>"
        let source = """
        <table id=kbtable><tr><th>节次<th>星期一<th>星期二<th>星期三<th>星期四<th>星期五<th>星期六<th>星期日
        <tr></tr><tr><th>第一大节\(cell)\(String(repeating: blank, count: 6))</tr>
        <tr></tr><tr><th>备注：<td colspan=7>\(note)</tr></table>
        """
        return try SchoolParsers.timetable(source, termId: term, campus: .huangjiahu)
    }

    func testNestedWrappedAndRepeatedMeetings() throws {
        let nested = try grid("""
        <td><div class=kbcontent>示例<b>化学</b><div class=wrap><span><font title='老师'>模拟<i>教师</i></font></span>
        <font title='周次（节次）'>1至8周 [ 01 至 02 节 ]</font></div>
        <table><tr><td title=教室>模拟楼<b>2</b>01</td></tr><tr><td></td></tr></table>-----
        示例化学<font title=老师>模拟教师</font><font title=教室>模拟楼201</font>
        <font title=' 周次(节次) '>1-8(周)[1-2节]</font></div>
        """, note: "课程设计 示例教师 17-18周<br>另行安排")
        XCTAssertEqual(nested.courses.count, 1)
        let course = try XCTUnwrap(nested.courses.first)
        XCTAssertEqual(course.name, "示例化学")
        XCTAssertEqual(course.teacher, "模拟教师")
        XCTAssertEqual(course.location, "模拟楼201")
        XCTAssertEqual(course.parsedWeeks, Array(1...8))
        XCTAssertEqual([course.startSection, course.endSection], [1, 2])
        XCTAssertEqual(nested.notes, ["课程设计 示例教师 17-18周 另行安排"])
        let encoded = try JSONEncoder().encode(nested)
        XCTAssertEqual(try JSONDecoder().decode(SchoolSyncedTimetable.self, from: encoded), nested)
        let earlier = Data(#"{"termId":"2026-2027-1","courses":[]}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(SchoolSyncedTimetable.self, from: earlier).notes, [])
    }

    func testUnplacedNotesDoNotInventALesson() throws {
        let result = try grid("<td><div class=kbcontent>&nbsp;</div>", note: "毕业实习 8-20周")
        XCTAssertTrue(result.courses.isEmpty)
        XCTAssertEqual(result.notes, ["毕业实习 8-20周"])
    }

    func testPartialOrMisalignedGridsAreRejected() {
        let time = "<font title='周次(节次)'>1-8(周)[1-2节]</font>"
        for cell in ["<td>空", "<td colspan=2><div class=kbcontent>&nbsp;</div>", "<td rowspan=2><div class=kbcontent>&nbsp;</div>",
                     "<td><div class=kbcontent>课</div>", "<td><div class=kbcontent>\(time)</div>",
                     "<td><div class=kbcontent>课\(time)<font title='周次（节次）'>1-8(周)[3-4节]</font></div>",
                     "<td><div class=kbcontent>课\(time)</div><div class=kbcontent></div>", ""] {
            XCTAssertThrowsError(try grid(cell), cell) { XCTAssertEqual($0 as? SchoolSyncError, .parseFailure) }
        }
    }

    func testTimingRanges() throws {
        func times(_ raw: String) throws -> [LocalCourse] {
            try grid("<td><div class=kbcontent>课<font title='周次(节次)'>\(raw)</font></div>").courses
        }
        for (raw, weeks) in [("1-6(单周),8-12(双周)[1节]", [1, 3, 5, 8, 10, 12]), ("1-2(周)、4-6(双周)[1节]", [1, 2, 4, 6]),
                             ("第1周至第3周[1节]", [1, 2, 3]), ("1 至 5 ( 单周 )[1节]", [1, 3, 5]),
                             ("1 - 3 , 5 周[1节]", [1, 2, 3, 5]), ("25周[1节]", [25])] {
            XCTAssertEqual(try times(raw).first?.parsedWeeks, weeks, raw)
        }
        let spans = try times("1-8(周)[01-02,5,6,11-12节]")
        XCTAssertEqual(spans.map(\.startSection), [1, 5, 11])
        XCTAssertEqual(spans.map(\.endSection), [2, 6, 12])
        XCTAssertEqual(try times("1-8(周)[30节]").first?.endSection, 30)
        for raw in ["1-26(周)[1节]", "1-8(周)[31节]", "1 2-8(周)[1节]", "1-8(周),机动[1节]", "1-8(周)[1 2节]", "0-3(周)[1节]"] {
            let pending = try times(raw)
            XCTAssertEqual(pending.count, 1, raw)
            XCTAssertTrue(pending[0].needsConfirmation, raw)
        }
    }

    func testLiveJSONMustNameItsSemester() async throws {
        func body(_ fields: String) -> String { "{\"provider\":\"wust-local\",\(fields)\"lessons\":[],\"notes\":[\"实习\"]}" }
        let complete = body(#""schoolYear":"2026-2027","semester":"1","#)
        let result = try SchoolParsers.timetable(complete, termId: term, campus: .qingshan, online: true)
        XCTAssertEqual(result.notes, ["实习"])
        for partial in ["", #""schoolYear":"2026-2027","#, #""semester":1,"#] {
            XCTAssertNoThrow(try SchoolParsers.timetable(body(partial), termId: term, campus: .qingshan))
            let (actor, _, _) = try await signedIn([.page(fixture("timetable")), .page(week), .page(body(partial))])
            let trace = SchoolSyncTrace()
            await expectFailure(.parseFailure) { _ = try await self.schedule(actor, trace: trace) }
            XCTAssertEqual(trace.failure(.parseFailure).reason, .unverifiedSource)
        }
    }

    // MARK: Grades

    func testInlineGradeValuesAndSchoolStatus() throws {
        let head = ["开课学期", "课程编号", "课程名称", "成绩", "学分", "绩点", "考试性质", "成绩标识"].map { "<th>\($0)" }.joined()
        func row(_ cells: String...) -> String { "<tr>" + cells.map { "<td>\($0)" }.joined() + "</tr>" }
        let rows = [row(term, "<b>D0</b><i>1</i>", "示例 <b>数学</b>", "9<b>5</b>", "2.<span>5</span>", "<u>4</u>.0", "正常考试", ""),
                    row(term, "D02", "体育", "优秀", "1", "", "", ""), row(term, "D03", "英语", "", "2", "", "缓考", ""),
                    row(term, "D04", "军训", "合格", "1", "", "免修", "认定"), row(term, "D05", "物理", "60", "3", "1", "补考", "重修"),
                    row(term, "D06", "化学", "0", "3", "0", "补考", ""), row(term, "D07", "实验", "良好", "0", "3", "正常", "")]
        let entries = try SchoolParsers.grades("<table id=dataList><tr>\(head)</tr>\(rows.joined())</table>").entries
        XCTAssertEqual(entries.map(\.code), (1...7).map { "D0\($0)" })
        XCTAssertEqual(entries[0].name, "示例 数学")
        XCTAssertEqual([entries[0].scoreText, entries[0].credit, entries[0].point], ["95", "2.5", "4.0"])
        XCTAssertEqual(entries.map(\.scoreText), ["95", "优秀", "", "合格", "60", "0", "良好"])
        XCTAssertEqual(entries.map(\.note), ["", "", "缓考", "免修 · 认定", "补考 · 重修", "补考", ""])
        XCTAssertEqual(entries.map(\.attemptType), [.regular, .regular, .regular, .regular, .retake, .makeup, .regular])
        let summary = GPACalculator.summarize(entries)
        XCTAssertEqual(summary.skipped.count, 4)
        XCTAssertEqual(summary.latestIDs, [entries[0].id, entries[4].id, entries[5].id])
        // 2.5 × 4.0 + 3 × 1 + 3 × 0 over 8.5 credits.
        XCTAssertEqual(summary.allAttempts?.credits, Decimal(string: "8.5"))
        XCTAssertEqual(summary.latestAttempt?.gpa, Decimal(13) / Decimal(string: "8.5")!)
    }

    func testMalformedGradeRowsAndUnverifiedEmptyResultsAreRejected() throws {
        let page = fixture("grades")
        for source in [page.replacingOccurrences(of: "<td>D01</td>", with: "<td></td>"),
                       page.replacingOccurrences(of: "<td>2025-2026-2</td>", with: "<td>2025-2026-3</td>"),
                       page.replacingOccurrences(of: "<td>D02</td>", with: "<td rowspan=2>D02</td>")] {
            XCTAssertThrowsError(try SchoolParsers.grades(source)) { XCTAssertEqual($0 as? SchoolSyncError, .parseFailure) }
        }
        XCTAssertTrue(try SchoolParsers.grades(#"{"courses":[]}"#).entries.isEmpty)
        XCTAssertThrowsError(try SchoolParsers.grades(#"{"courses":[]}"#, online: true))
        XCTAssertTrue(try SchoolParsers.grades(#"{"provider":"wust","courses":[]}"#, online: true).entries.isEmpty)
        let nested = page.replacingOccurrences(of: "<td>95</td>", with: "<td><table><tr><td>95</td></tr></table></td>")
        XCTAssertEqual(try SchoolParsers.grades(nested).entries.last?.scoreText, "95")
    }

    // MARK: Session

    func testRotatedCookieSurvivesABadPageAndARestart() async throws {
        let store = InMemoryCredentialStore()
        let (actor, _, scope) = try await signedIn([
            .page("<p>changed</p>", cookie: "JSESSIONID=rotated; Path=/jsxsd")
        ], store: store)
        await expectFailure(.parseFailure) { _ = try await self.schedule(actor) }
        let network = MockHTTPTransport([.page(fixture("grade-query")), .page(fixture("grades"))])
        let relaunched = session(network, store: store)
        try await relaunched.restore(scope)
        let grades = try await relaunched.fetchGrades(scope: scope)
        XCTAssertEqual(grades.entries.count, 5)
        let requests = await network.requests
        XCTAssertEqual(requests.first?.headers["Cookie"], "JSESSIONID=rotated")
    }

    func testRejectedResponsesDoNotReplaceTheSavedCookie() async throws {
        for response in [SchoolHTTPResponse(status: 500, headers: ["Set-Cookie": "JSESSIONID=bad; Path=/jsxsd"]),
                         .redirect("/jsxsd/framework/xsMain_new.jsp", cookie: "JSESSIONID=bad; Path=/jsxsd"),
                         .page("<title>系统维护中</title>", cookie: "JSESSIONID=bad; Path=/jsxsd")] {
            let store = InMemoryCredentialStore()
            let (actor, _, scope) = try await signedIn([response], store: store)
            do { _ = try await schedule(actor); XCTFail("Expected a failure") } catch {}
            XCTAssertFalse(String(decoding: try XCTUnwrap(store.load(for: scope)), as: UTF8.self).contains("bad"))
        }
    }

    func testOneCancelledReaderLeavesTheOthersWaiting() async throws {
        let gate = ResponseGate()
        let network = MockHTTPTransport { request, _ in
            if request.url == SchoolEndpoints.gradeQuery { return .page(fixture("grade-query")) }
            if request.url == SchoolEndpoints.gradeList { await gate.pause(); return .page(fixture("grades")) }
            return .page("")
        }
        let actor = session(network)
        try await actor.loginInteractively()
        let first = Task { try await actor.fetchGrades() }
        await gate.waitForRequest()
        let trace = SchoolSyncTrace(.gradeGet)
        let second = Task { try await actor.fetchGrades(trace: trace) }
        while await actor.waitingReaders < 2 { await Task.yield() }
        first.cancel()
        // The cancelled caller returns at once, while the server is still busy.
        await expectFailure(.cancelled) { _ = try await first.value }
        await gate.resume()
        let grades = try await second.value
        XCTAssertEqual(grades.entries.count, 5)
        XCTAssertEqual(trace.success(.persist).presence(.gradeTable), .present)
        let requests = await network.requests
        XCTAssertEqual(requests.count, 3)
    }

    func testLastCancelledReaderStopsTheRequestAndTheNextOneStartsAgain() async throws {
        let gate = ResponseGate()
        let network = MockHTTPTransport { request, index in
            if request.url == SchoolEndpoints.gradeQuery, index == 1 { await gate.pause() }
            if request.url == SchoolEndpoints.gradeQuery { return .page(fixture("grade-query")) }
            return .page(request.url == SchoolEndpoints.gradeList ? fixture("grades") : "")
        }
        let actor = session(network)
        try await actor.loginInteractively()
        let only = Task { try await actor.fetchGrades() }
        await gate.waitForRequest()
        only.cancel()
        await expectFailure(.cancelled) { _ = try await only.value }
        let next = Task { try await actor.fetchGrades() }
        while await actor.waitingReaders < 1 { await Task.yield() }
        let held = await network.requests
        XCTAssertEqual(held.count, 2, "A new read must wait for the abandoned one to leave the connection")
        await gate.resume()
        let grades = try await next.value
        XCTAssertEqual(grades.entries.count, 5)
        let requests = await network.requests
        XCTAssertEqual(requests.map(\.url), [SchoolEndpoints.probe, SchoolEndpoints.gradeQuery,
                                             SchoolEndpoints.gradeQuery, SchoolEndpoints.gradeList])
    }

    // MARK: Diagnostics

    func testTraceNeverCarriesPortalContent() async throws {
        let secrets = ["202612345678", "SECRET_TOKEN", "示例秘密课程", "secret.invalid", "97.25", "PRIVATE_FIELD"]
        let hostile = secrets.joined(separator: " ")
        let grid = fixture("timetable").replacingOccurrences(of: "示例数学", with: hostile)
        let bodies: [[SchoolHTTPResponse]] = [
            [.page("<p>\(hostile)</p>")], [.init(status: 418, headers: ["Location": hostile], body: Data(hostile.utf8))],
            [.redirect("https://secret.invalid/?q=SECRET_TOKEN")],
            [.page(page(("</form>", "<input type=hidden name=PRIVATE_FIELD_token value=SECRET_TOKEN><input type=hidden name=PRIVATE_FIELD_token></form>"))), .page(hostile)],
            [.page(fixture("timetable")), .page("<li id=li_showWeek>第\(hostile)周</li>"), .page(hostile)],
            [.page(fixture("timetable")), .page(week), .page(grid.replacingOccurrences(of: "kbtable", with: hostile))]
        ]
        let ring = DiagnosticsRingBuffer()
        for steps in bodies {
            let (actor, _, _) = try await signedIn(steps)
            let trace = SchoolSyncTrace()
            do {
                _ = try await schedule(actor, trace: trace)
                XCTFail("Expected a failure")
            } catch {
                for detail in [trace.failure(.sanitized(error), markers: [.previousRetained]), trace.warning].compactMap({ $0 }) {
                    await ring.append(DiagnosticsEntry(timestamp: .distantPast, appVersion: "1.0", commitShort: "abcdef0",
                        channel: .debug, osVersion: "17", action: .schoolSchedule, outcome: .failure, durationMs: 3,
                        schoolSync: detail))
                }
            }
        }
        let entries = await ring.entries()
        let output = String(decoding: try JSONEncoder().encode(entries), as: UTF8.self) + (await ring.report())
        for secret in secrets + ["2026-2027", "<", "xnxq01id", "JSESSIONID", "wust.edu.cn"] {
            XCTAssertFalse(output.contains(secret), secret)
        }
        XCTAssertTrue(output.contains("result=previousRetained"))
        XCTAssertTrue(output.contains("status=418"))
        XCTAssertGreaterThanOrEqual(entries.count, bodies.count)
    }
}
