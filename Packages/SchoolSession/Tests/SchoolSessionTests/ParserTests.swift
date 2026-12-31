import Foundation
import WikiCore
import WikiContract
import XCTest
@testable import SchoolSession

final class ParserTests: XCTestCase {
    private let term = "2026-2027-1"

    func testWUSTLegacyBlankPageRedirectWithLangugeTypo() throws {
        for html in [PortalFixture.expired, PortalFixture.expired.replacingOccurrences(of: "languge", with: "LANGUGE"),
                     PortalFixture.expired.replacingOccurrences(of: "languge", with: "language"),
                     PortalFixture.expired.replacingOccurrences(of: "lyuapServer", with: "authserver")] {
            let document = try PortalHTML.parse(html)
            XCTAssertTrue(document.hasLoginRedirect)
            XCTAssertTrue(document.requiresLogin)
        }
        for inert in ["<!-- \(PortalFixture.expired) -->", "<template>\(PortalFixture.expired)</template>",
                      PortalFixture.expired.replacingOccurrences(of: "languge", with: "type='text/template' languge"),
                      PortalFixture.expired.replacingOccurrences(of: "auth.wust.edu.cn", with: "auth.wust.edu.cn.invalid")] {
            XCTAssertFalse(try PortalHTML.parse(inert).requiresLogin)
        }
    }

    func testStructuralLoginDetectionIgnoresInertMarkup() throws {
        let login = "<form action='/jsxsd/login'><input type=password></form>"
        let redirect = "top.location.href='https://auth.wust.edu.cn/authserver/login';"
        for source in [
            "<!-- \(login) -->", "<template>\(login)</template>", "<div hidden>\(login)</div>",
            "<noscript>\(login)</noscript>", "<form style='display: none'><input type=password></form>",
            "<form action='/jsxsd/preferences'><input type=password></form>",
            "<form><input type=password disabled></form>", "<title>教务系统登录记录</title>",
            "<script>function logout() { \(redirect) }</script>", "<script>// \(redirect)</script>",
            "<script>const template = \"\(redirect)\";</script>", "<script type='text/template'>\(redirect)</script>",
            "<script src='/example.js'>\(redirect)</script>", "<script>location='/jsxsd/framework/main.jsp'</script>",
            "<script>location='https://auth.wust.edu.cn.invalid/authserver/login'</script>"
        ] {
            XCTAssertFalse(try PortalHTML.parse(source).requiresLogin, source)
        }
        for source in [
            login, fixture("login"), "<title>武汉科技大学统一身份认证</title>", "<title>登录 - 教务系统</title>",
            "<script>\(redirect)</script>", "<script>location = '/jsxsd/login.jsp';</script>",
            "<script type='text/javascript'> window.location.replace(\"/jsxsd/sso.jsp\"); </script>",
            "<script>parent.location.assign('https://auth.wust.edu.cn/lyuapServer/login')</script>"
        ] {
            XCTAssertTrue(try PortalHTML.parse(source).requiresLogin, source)
        }
    }

    func testLoginAndSyncFailIndependently() throws {
        let timetable = fixture("timetable")
        let optional = timetable.replacingOccurrences(of: "<select name=\"xnxq01id\">",
            with: "<select name=\"xnxq01id\"><option value=''>请选择</option>")
        XCTAssertEqual(try SchoolParsers.terms(optional), try SchoolParsers.terms(timetable))
        let repeated = timetable.replacingOccurrences(of: "</form>", with: "<input type=hidden name=csrf></form>")
        XCTAssertThrowsError(try SchoolParsers.timetableRequest(PortalHTML.parse(repeated), termId: term)) {
            XCTAssertEqual($0 as? SchoolSyncError, .unsupportedPortalResponse)
        }
        XCTAssertThrowsError(try SchoolHTTPResponse(body: Data([0xbd, 0xcc, 0xce, 0xf1])).text()) {
            XCTAssertEqual($0 as? SchoolSyncError, .parseFailure)
        }
        let frames = "<frameset><frame src='/jsxsd/framework/xsMain_new.jsp'></frameset>"
        XCTAssertFalse(try PortalHTML.parse(frames).requiresLogin)
        XCTAssertThrowsError(try SchoolParsers.terms(frames))
        XCTAssertThrowsError(try SchoolParsers.calendar("<li id=li_showWeek>第?周</li>", termId: term, on: .distantPast))
        XCTAssertThrowsError(try SchoolParsers.grades(fixture("grades").replacingOccurrences(of: "</table>", with: "")))
    }

    func testTermPickerAndCalendarMarkup() throws {
        let terms = try SchoolParsers.terms(fixture("timetable"))
        XCTAssertEqual(terms.map(\.id), ["2026-2027-2", term])
        XCTAssertEqual(terms.first(where: \.isCurrent)?.id, term)
        let sunday = try XCTUnwrap(CampusCalendar.date("2026-09-13"))
        for label in [
            #"<li id="li_showWeek">第 2 周 / 20 周</li>"#,
            ##"<script>$("#li_showWeek").html("第<b>2</b>周\/20周");</script>"##
        ] {
            let result = try SchoolParsers.calendar(label, termId: term, on: sunday)
            XCTAssertEqual(result.week1Monday, "2026-08-31")
            XCTAssertEqual(result.endExclusive, "2027-01-18")
        }
    }

    func testRejectInvalidOrAmbiguousAnchors() throws {
        let now = try XCTUnwrap(CampusCalendar.date("2026-09-07"))
        for stamp in ["第0周/16周", "第3周/2周", "第2周/17周 第3周/17周", "假期", "第1周/9999周"] {
            XCTAssertThrowsError(try SchoolParsers.calendar("<li id='li_showWeek'>\(stamp)</li>", termId: term, on: now)) {
                XCTAssertEqual($0 as? SchoolSyncError, .parseFailure)
            }
        }
        XCTAssertThrowsError(try SchoolParsers.terms(fixture("timetable").replacingOccurrences(of: "2026-2027-2", with: term)))
        XCTAssertFalse(SchoolParsers.validTerm("2026-2028-1"))
        XCTAssertFalse(SchoolParsers.validTerm("2026-2027-3"))
        XCTAssertFalse(SchoolParsers.validCalendar(SchoolSyncedTerm(id: term, week1Monday: "2026-09-01")))
    }

    func testJSONCalendarAndTermList() throws {
        let raw = #"{"id":"2026-2027-1","isCurrent":true,"week1Monday":"2026-08-31","endExclusive":"2027-01-18"}"#
        let result = try SchoolParsers.calendar(raw, termId: term, on: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(try SchoolParsers.terms("{\"terms\":[\(raw)]}"), [result])
        XCTAssertTrue(result.definition.confirmed)
        XCTAssertThrowsError(try SchoolParsers.terms(#"{"terms":[]}"#))
    }

    func testTimetableConflictsParityDisjointAndUnconfirmedRows() throws {
        let source = fixture("timetable")
        let schedule = try SchoolParsers.timetable(source, termId: term, campus: .qingshan)
        XCTAssertEqual(schedule, try SchoolParsers.timetable(source, termId: term, campus: .qingshan))
        let rows = schedule.courses
        XCTAssertEqual(rows.count, 5)
        XCTAssertTrue(rows.allSatisfy { $0.source == .schoolSynced && $0.campus == .qingshan && $0.termId == term })
        XCTAssertEqual(rows[0].name, "示例数学")
        XCTAssertEqual(rows[0].teacher, "示例教师")
        XCTAssertEqual(rows[0].location, "模拟楼101")
        XCTAssertEqual(rows[0].parsedWeeks, [1, 3, 5, 7, 11, 13, 15])
        XCTAssertEqual(rows[1].endSection, 3)
        XCTAssertEqual(rows[2].parsedWeeks, [2, 4, 6, 8])
        XCTAssertEqual(rows[3].startSection, 5)
        XCTAssertEqual(rows[3].endSection, 6)
        let pending = try XCTUnwrap(schedule.unconfirmed.first)
        XCTAssertEqual(pending.weeksRaw, "另行通知(周)")
        XCTAssertEqual(pending.sectionsRaw, "待定节")
        XCTAssertNil(pending.parsedWeeks)
        XCTAssertFalse(pending.hasValidSections)
        let agenda = TodayAgendaEngine.lessons(courses: rows, week: 1, day: 1, campusTimes: [])
        XCTAssertEqual(agenda.map(\.columnCount), [2, 2])
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
    }

    func testUnusualTimingIsPreserved() throws {
        for raw in ["周次及节次待通知", "1-26(周)[1-2节]", "1-4(周)[7-3节]"] {
            let input = fixture("timetable").replacingOccurrences(of: "另行通知(周)[待定节]", with: raw)
            let result = try SchoolParsers.timetable(input, termId: term, campus: .huangjiahu)
            let row = try XCTUnwrap(result.unconfirmed.first)
            XCTAssertTrue(raw.contains(row.weeksRaw))
            XCTAssertEqual(result.unconfirmed.count, 1)
        }
    }

    func testMixedParityAndUnreadableFragments() throws {
        for (periods, expected) in [("1-6(单周),8-12(双周)", [1, 3, 5, 8, 10, 12] as [Int]?),
                                     ("1-2(周)、4-6(双周)", [1, 2, 4, 6]), ("1-6(单周),待定", nil)] {
            let source = fixture("timetable").replacingOccurrences(of: "1-8,11-16(单周)", with: periods)
            let grid = try SchoolParsers.timetable(source, termId: term, campus: .huangjiahu)
            let course = try XCTUnwrap(grid.courses.first)
            XCTAssertEqual(course.weeksRaw, periods)
            XCTAssertEqual(course.parsedWeeks, expected)
        }
    }

    func testRejectPartialTablesAndIncorrectHeadings() {
        let input = fixture("timetable")
        for source in ["", "<table id=kbtable><tr></tr></table>", "<html>教务系统</html>",
                       input.replacingOccurrences(of: "</table>", with: ""),
                       input.replacingOccurrences(of: "星期日", with: "星期一"),
                       input.replacingOccurrences(of: "kbcontent", with: "unknown"),
                       input.replacingOccurrences(of: "周次(节次)", with: "未知")] {
            XCTAssertThrowsError(try SchoolParsers.timetable(source, termId: term, campus: .huangjiahu)) {
                XCTAssertEqual($0 as? SchoolSyncError, .parseFailure)
            }
        }
    }

    func testJSONTimetable() throws {
        let input = fixture("timetable", type: "json")
        let result = try SchoolParsers.timetable(input, termId: term, campus: .huangjiahu)
        XCTAssertEqual(result.courses.map(\.startSection), [1, 4, 0, 3])
        XCTAssertEqual(result.courses.map(\.endSection), [2, 4, 0, 4])
        XCTAssertEqual(result.courses.first?.parsedWeeks, [1, 3, 5, 7])
        XCTAssertEqual(result.unconfirmed.map(\.sectionsRaw), ["未知"])
        XCTAssertThrowsError(try SchoolParsers.timetable(input, termId: "2026-2027-2", campus: .huangjiahu))
    }

    func testMultiTermGradesAndGPASkips() throws {
        let result = try SchoolParsers.grades(fixture("grades"))
        XCTAssertEqual(result, try SchoolParsers.grades(fixture("grades")))
        XCTAssertEqual(result.entries.count, 5)
        XCTAssertEqual(result.entries[1].replacementTerm, term)
        XCTAssertEqual(result.entries[1].attemptType, .retake)
        XCTAssertEqual(result.entries[2].attemptType, .makeup)
        XCTAssertEqual(result.entries[3].scoreText, "合格")
        XCTAssertEqual(result.entries[4].credit, "0")
        let summary = GPACalculator.summarize(result.entries)
        XCTAssertEqual(summary.allAttempts?.count, 3)
        XCTAssertEqual(summary.latestAttempt?.count, 2)
        XCTAssertEqual(summary.latestAttempt?.gpa, Decimal(string: "2.66"))
        XCTAssertEqual(summary.skipped.count, 2)
        XCTAssertThrowsError(try SchoolParsers.grades(fixture("grades"), termId: term))
    }

    func testJSONGradesRetainNumbersAndNonNumericScores() throws {
        let entries = try SchoolParsers.grades(fixture("grades", type: "json")).entries
        XCTAssertEqual(entries.map(\.credit), ["2.5", "1"])
        XCTAssertEqual(entries.map(\.scoreText), ["80", "通过"])
        XCTAssertEqual(entries.map(\.point), ["3", ""])
    }

    func testGradePaginationAndCorruptionRejected() {
        let page = fixture("grades")
        for invalid in ["", "<table id='dataList'></table>", page + "<a rel='next'>更多</a>",
                        page + "共 2 页", page + "共 19 条记录", page.replacingOccurrences(of: "学分", with: "成绩"),
                        page.replacingOccurrences(of: "<td>3</td>", with: ""), #"{ "courses": [{}] }"#] {
            XCTAssertThrowsError(try SchoolParsers.grades(invalid)) {
                XCTAssertEqual($0 as? SchoolSyncError, .parseFailure)
            }
        }
    }

    func testExplicitNoGradesIsDifferentFromHeaderOnly() throws {
        let prefix = "<table id='dataList'><tr><th>开课学期</th><th>课程编号</th><th>课程名称</th><th>成绩</th></tr>"
        XCTAssertThrowsError(try SchoolParsers.grades(prefix + "</table>"))
        let empty = prefix + "<tr><td colspan=4>未查询到数据</td></tr></table>"
        XCTAssertTrue(try SchoolParsers.grades(empty).entries.isEmpty)
    }
}
