import Foundation
import WikiContract
import WikiCore
import XCTest

final class AgendaTests: XCTestCase {
    private let term = "2026-2027-1"
    private let times = [["08:20", "09:05"], ["09:15", "10:00"], ["10:20", "11:05"], ["11:15", "12:00"]]

    private func date(_ time: String) throws -> Date {
        try XCTUnwrap(ISO8601DateFormatter().date(from: time))
    }

    private func course(_ name: String, _ start: Int, _ end: Int, day: Int = 1,
                        weeks: [Int]? = [2], termId: String = "2026-2027-1") throws -> LocalCourse {
        try LocalCourse(name: name, day: day, startSection: start, endSection: end,
                        weeksRaw: weeks?.map(String.init).joined(separator: ",") ?? "另行通知",
                        parsedWeeks: weeks, campus: .huangjiahu, termId: termId)
    }

    private func document(confirmed: Bool = true) -> TermsDocument {
        TermsDocument(terms: [
            TermDefinition(id: term, week1Monday: "2026-08-31", confirmed: confirmed),
            TermDefinition(id: "2026-2027-2", week1Monday: nil, confirmed: false)
        ])
    }

    private func agenda(_ time: String, courses: [LocalCourse]? = nil, campusTimes: [[String]]? = nil) throws -> TodayAgenda {
        let rows = try courses ?? [course("后", 3, 4), course("前", 1, 2)]
        return try TodayAgendaEngine.agenda(now: date("2026-09-07T\(time)+08:00"), document: document(),
                                           termId: term, courses: rows, campusTimes: campusTimes ?? times)
    }

    func testBeforeFirstMidClassBetweenAndAfterLast() throws {
        let before = try agenda("08:00:00")
        XCTAssertEqual(before.weekday, 1)
        XCTAssertEqual(before.teachingWeek, .week(2))
        XCTAssertEqual(before.lessons.map(\.course.name), ["前", "后"])
        XCTAssertEqual(before.nextOrCurrentLesson?.status, .upcoming(minutesUntilStart: 20))
        XCTAssertEqual(before.remainingLessons.count, 2)
        XCTAssertTrue(before.finishedLessons.isEmpty)
        let current = try agenda("09:00:00")
        XCTAssertEqual(current.nextOrCurrentLesson?.status, .inProgress(remainingMinutes: 60))
        XCTAssertEqual(current.nextOrCurrentLesson?.clockRange, "08:20–10:00")
        XCTAssertEqual(try agenda("08:20:00").nextOrCurrentLesson?.status, .inProgress(remainingMinutes: 100))
        XCTAssertEqual(try agenda("09:59:59").nextOrCurrentLesson?.status, .inProgress(remainingMinutes: 1))
        let between = try agenda("10:00:00")
        XCTAssertEqual(between.nextOrCurrentLesson?.course.name, "后")
        XCTAssertEqual(between.nextOrCurrentLesson?.status, .upcoming(minutesUntilStart: 20))
        XCTAssertEqual(between.finishedLessons.map(\.course.name), ["前"])
        XCTAssertEqual(between.remainingLessons.count, 1)
        let after = try agenda("12:00:00")
        XCTAssertNil(after.nextOrCurrentLesson)
        XCTAssertTrue(after.remainingLessons.isEmpty)
        XCTAssertEqual(after.finishedLessons.count, 2)
    }

    func testShanghaiMidnightWeekendAndWeekFilters() throws {
        let rows = try [course("周日", 1, 1, day: 7, weeks: [1]), course("周一", 2, 2),
                        course("其他学期", 1, 1, termId: "2026-2027-2"), course("其他周", 1, 1, weeks: [1])]
        func at(_ instant: String) throws -> TodayAgenda {
            try TodayAgendaEngine.agenda(now: date(instant), document: document(), termId: term,
                                         courses: rows, campusTimes: times)
        }
        let saturday = try at("2026-09-05T00:00:00Z")
        XCTAssertEqual(saturday.weekday, 6)
        XCTAssertTrue(saturday.lessons.isEmpty)
        let sunday = try at("2026-09-06T15:59:59Z")
        XCTAssertEqual(sunday.weekday, 7)
        XCTAssertEqual(sunday.finishedLessons.map(\.course.name), ["周日"])
        let monday = try at("2026-09-06T16:00:00Z")
        XCTAssertEqual(monday.weekday, 1)
        XCTAssertEqual(monday.teachingWeek, .week(2))
        XCTAssertEqual(monday.lessons.map(\.course.name), ["周一"])
    }

    func testOverridePrecedesBaselineAndNeverLeaksBetweenTerms() throws {
        let now = try date("2026-09-07T09:00:00+08:00")
        let rows = try [course("第一周", 1, 1, weeks: [1]), course("待确认", 1, 1, weeks: nil)]
        let pending = TodayAgendaEngine.agenda(now: now, document: document(confirmed: false), termId: term,
                                               courses: rows, campusTimes: times)
        XCTAssertEqual(pending.teachingWeek, .unconfirmed(termId: term))
        XCTAssertTrue(pending.lessons.isEmpty)
        XCTAssertEqual(pending.unconfirmedCourses.map(\.name), ["待确认"])
        let override = UserTermOverride(termId: term, week1Monday: "2026-09-07", updatedAtISO8601: "2026-09-07T01:00:00Z")
        for baseline in [document(), document(confirmed: false), nil] as [TermsDocument?] {
            let active = TodayAgendaEngine.agenda(now: now, document: baseline, termId: term, overrides: [override],
                                                  courses: rows, campusTimes: times)
            XCTAssertEqual(active.teachingWeek, .week(1))
            XCTAssertEqual(active.lessons.map(\.course.name), ["第一周"])
        }
        XCTAssertEqual(TeachingWeekCalculator.calculate(now: now, document: document(),
                                                       termId: "2026-2027-2", overrides: [override]),
                       .unconfirmed(termId: "2026-2027-2"))
    }

    func testTermLimitsMondayValidationAndSnap() throws {
        let override = UserTermOverride(termId: term, week1Monday: "2026-08-31", updatedAtISO8601: "2026-09-07T01:00:00Z")
        for (instant, expected) in [("2026-08-30", TeachingWeek.beforeTerm), ("2027-02-21", .week(25)),
                                    ("2027-02-22", .outOfRange), ("2027-03-01", .outOfRange)] {
            let now = try date(instant + "T00:00:00+08:00")
            XCTAssertEqual(TeachingWeekCalculator.calculate(now: now, document: document(), termId: term,
                                                          overrides: [override]), expected)
        }
        let sunday = try date("2026-09-13T15:59:59Z")
        XCTAssertEqual(CampusCalendar.dayString(CampusCalendar.monday(containing: sunday)), "2026-09-07")
        XCTAssertNil(CampusCalendar.date("2026-02-30"))
        XCTAssertNil(CampusCalendar.date("2026-9-7"))
        for invalid in ["2026-09-01", "invalid"] {
            let bad = UserTermOverride(termId: term, week1Monday: invalid, updatedAtISO8601: override.updatedAtISO8601)
            XCTAssertEqual(TeachingWeekCalculator.calculate(now: sunday, document: document(), termId: term,
                                                          overrides: [bad]), .outOfRange)
        }
    }

    func testEarlierNextTermAndExplicitEndCutOffSelectedTerm() throws {
        let monday = try date("2027-02-08T00:00:00+08:00")
        let current = TermDefinition(id: term, week1Monday: "2026-08-31", confirmed: true)
        let spring = TermDefinition(id: "2026-2027-2", week1Monday: "2027-02-08", confirmed: true)
        let calendar = TermsDocument(terms: [current, spring])
        XCTAssertEqual(TeachingWeekCalculator.calculate(now: monday, document: calendar, termId: term), .outOfRange)
        XCTAssertEqual(TeachingWeekCalculator.calculate(now: monday, document: calendar, termId: spring.id), .week(1))
        let springOverride = UserTermOverride(termId: spring.id, week1Monday: "2027-02-08",
                                              updatedAtISO8601: "2027-02-08T01:00:00Z")
        let protected = TodayAgendaEngine.agenda(now: monday, document: document(), termId: term,
                                                 overrides: [springOverride], courses: [], campusTimes: times)
        XCTAssertEqual(protected.teachingWeek, .outOfRange)
        let later = UserTermOverride(termId: spring.id, week1Monday: "2027-02-15",
                                    updatedAtISO8601: "2027-02-08T01:00:00Z")
        XCTAssertEqual(TeachingWeekCalculator.calculate(now: monday, document: calendar,
                                                       termId: term, overrides: [later]), .week(24))
        let short = TermDefinition(id: term, week1Monday: "2026-08-31", endExclusive: "2027-02-08", confirmed: true)
        XCTAssertEqual(TeachingWeekCalculator.calculate(now: monday, document: TermsDocument(terms: [short]),
                                                       termId: term), .outOfRange)
    }

    func testSchoolDatesOverrideTheBundleAndRespectUserSettings() throws {
        let now = try date("2026-09-14T08:30:00+08:00")
        let school = TermDefinition(id: term, week1Monday: "2026-09-07", confirmed: true)
        let unknown = TermDefinition(id: term, week1Monday: nil, confirmed: false)
        let custom = UserTermOverride(termId: term, week1Monday: "2026-09-14", updatedAtISO8601: "2026-09-14T00:00:00Z")
        XCTAssertEqual(TeachingWeekCalculator.calculate(now: now, document: document(), termId: term,
                                                       syncedTerms: [unknown]), .week(3))
        XCTAssertEqual(TeachingWeekCalculator.calculate(now: now, document: document(), termId: term,
                                                       syncedTerms: [school]), .week(2))
        XCTAssertEqual(TeachingWeekCalculator.calculate(now: now, document: nil, termId: term,
                                                       syncedTerms: [unknown]), .unconfirmed(termId: term))
        XCTAssertEqual(TeachingWeekCalculator.calculate(now: now, document: nil, termId: term),
                       .unconfirmed(termId: term))
        let past = TermDefinition(id: term, week1Monday: "2026-08-31", endExclusive: "2026-09-07", confirmed: true)
        XCTAssertEqual(TeachingWeekCalculator.calculate(now: now, document: nil, termId: term,
                                                       overrides: [custom], syncedTerms: [past]), .week(1))
        XCTAssertEqual(TeachingWeekCalculator.calculate(now: now, document: document(), termId: term,
                                                       overrides: [custom], syncedTerms: [school]), .week(1))
        let agenda = try TodayAgendaEngine.agenda(now: now, document: document(), termId: term,
                                                  syncedTerms: [school], courses: [course("同步", 1, 2)], campusTimes: times)
        XCTAssertEqual(agenda.teachingWeek, .week(2))
        XCTAssertEqual(agenda.nextOrCurrentLesson?.course.name, "同步")
    }

    func testCampusSwitchAndUnavailableClock() throws {
        let rows = try [course("正常", 1, 2), course("晚课", 11, 12)]
        let other = try agenda("09:00:00", courses: rows, campusTimes: [["08:00", "08:45"], ["08:55", "09:40"]])
        XCTAssertEqual(other.nextOrCurrentLesson?.clockRange, "08:00–09:40")
        XCTAssertEqual(other.nextOrCurrentLesson?.status, .inProgress(remainingMinutes: 40))
        XCTAssertNil(other.lessons.last?.clockRange)
        XCTAssertEqual(other.lessons.last?.status, .untimed)
        let unknown = try agenda("09:00:00", courses: rows, campusTimes: [["bad", "09:05"], []])
        XCTAssertEqual(unknown.lessons.count, 2)
        XCTAssertNil(unknown.nextOrCurrentLesson)
        XCTAssertTrue(unknown.unconfirmedCourses.isEmpty)
    }

    func testConflictingColumnsAndUnconfirmedCourses() throws {
        let rows = try [course("A", 1, 2), course("B", 2, 3), course("C", 3, 4),
                        course("未知周次", 1, 2, day: 6, weeks: nil), course("未知节次", 2, 1),
                        course("其他学期", 0, 0, termId: "2026-2027-2")]
        let day = try agenda("09:20:00", courses: rows)
        XCTAssertEqual(day.lessons.map(\.columnCount), [2, 2, 2])
        XCTAssertEqual(day.lessons.map(\.column), [0, 1, 0])
        XCTAssertEqual(day.unconfirmedCourses.map(\.name), ["未知周次", "未知节次"])
        XCTAssertEqual(day.nextOrCurrentLesson?.course.name, "A")
    }
}
