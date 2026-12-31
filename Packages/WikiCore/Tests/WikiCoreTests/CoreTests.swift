import Foundation
import WikiContract
import WikiCore
import XCTest

final class CoreTests: XCTestCase {
    private func fixture<T: Decodable>(_ name: String) throws -> T {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json"))
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }

    func testWeekBoundaries() throws {
        struct Vector: Decodable {
            let now, expected: String
            let end: String?
            let confirmed: Bool?
        }
        let vectors: [Vector] = try fixture("weeks")
        for vector in vectors {
            let json = """
            {"schemaVersion":1,"timeZone":"Asia/Shanghai","terms":[
                {"id":"fall","week1Monday":"2026-08-31","confirmed":\(vector.confirmed ?? true),
                 "endExclusive":\(vector.end.map { "\"\($0)\"" } ?? "null")},
                {"id":"spring","week1Monday":null,"confirmed":false}]}
            """
            let terms = try JSONDecoder().decode(TermsDocument.self, from: Data(json.utf8))
            let date = try XCTUnwrap(ISO8601DateFormatter().date(from: vector.now))
            let expected: TeachingWeek
            switch vector.expected {
            case "beforeTerm": expected = .beforeTerm
            case "outOfRange": expected = .outOfRange
            case "unconfirmed": expected = .unconfirmed(termId: "fall")
            default: expected = .week(try XCTUnwrap(Int(vector.expected)))
            }
            XCTAssertEqual(TeachingWeekCalculator.calculate(now: date, document: terms), expected, vector.now)
        }
    }

    func testSchedule() throws {
        struct Input<T: Decodable>: Decodable { let raw: String; let expected: T? }
        struct Span: Decodable { let start, length: Int; let expected: [[Int]] }
        struct Conflicts: Decodable { let intervals: [[Int]]; let expected: [Int] }
        struct Vectors: Decodable {
            let weeks: [Input<[Int]>]
            let sections: [Input<[[Int]]>]
            let range: Span
            let conflicts: Conflicts
        }
        let vectors: Vectors = try fixture("schedule")
        for item in vectors.weeks { XCTAssertEqual(ScheduleParser.parseWeeks(item.raw), item.expected, item.raw) }
        for item in vectors.sections { XCTAssertEqual(ScheduleParser.parseSections(item.raw), item.expected, item.raw) }
        let range = vectors.range
        XCTAssertEqual(ScheduleParser.sectionsFromRange(start: range.start, length: range.length), range.expected)
        XCTAssertNil(ScheduleParser.sectionsFromRange(start: 30, length: Int.max))
        let items = vectors.conflicts.intervals.map { (start: $0[0], end: $0[1]) }
        XCTAssertEqual(ScheduleParser.conflictColumnCounts(for: items), vectors.conflicts.expected)
        XCTAssertEqual(ScheduleParser.conflictColumnCounts(for: [(2, 4), (1, 2), (1, 2)]), [3, 3, 3])
    }

    func testGPA() throws {
        struct Expected: Decodable { let credits, gpa: Decimal; let skipped: Int }
        struct Vectors: Decodable {
            let attempts, ambiguous: [GPACalculator.Attempt]
            let allAttempts, latestAttempt: Expected
        }
        let vectors: Vectors = try fixture("gpa")
        for (policy, expected) in [(GPACalculator.Policy.allAttempts, vectors.allAttempts), (.latestAttempt, vectors.latestAttempt)] {
            let value = try XCTUnwrap(GPACalculator.calculate(vectors.attempts, policy: policy))
            XCTAssertEqual(value.credits, expected.credits)
            XCTAssertEqual(value.gpa, expected.gpa)
            XCTAssertEqual(value.skipped, expected.skipped)
        }
        XCTAssertNil(GPACalculator.calculate(vectors.ambiguous, policy: .latestAttempt))
        for kind in [GPACalculator.Kind.makeup, .resit, .retake] {
            let extra = GPACalculator.Attempt(code: "X", term: "2026-2027-1", credit: "2", point: "4",
                                              replacementTerm: "--/--", kind: kind)
            XCTAssertEqual(GPACalculator.calculate(vectors.ambiguous + [extra], policy: .latestAttempt)?.gpa, 4)
        }
        for invalid in ["优秀", "-1", "1e3", "3foo", "", "NaN"] {
            let row = GPACalculator.Attempt(code: "", term: "", credit: "1", point: invalid)
            XCTAssertNil(GPACalculator.calculate([row], policy: .allAttempts))
        }
    }

    private func grade(_ code: String, _ term: String, credit: String = "2", _ point: String,
                       _ kind: GradeAttemptType = .regular, replacing: String? = nil) -> LocalGradeEntry {
        LocalGradeEntry(term: term, code: code, name: code, credit: credit, point: point, attemptType: kind,
                        replacementTerm: replacing)
    }

    func testTiedAttemptsNeverDependOnTheirOrder() throws {
        let low = grade("DEMO", "2026-2027-1", "1")
        let high = grade("DEMO", "2026-2027-1", "4")
        let other = grade("OTHER", "2026-2027-1", "3")
        for rows in [[low, high, other], [high, other, low], [other, high, low]] {
            let summary = GPACalculator.summarize(rows)
            XCTAssertEqual(summary.allAttempts?.count, 3)
            XCTAssertNil(summary.latestAttempt)
            XCTAssertEqual(summary.latestIDs, [other.id])
            XCTAssertEqual(summary.unresolved.map(Set.init), [[low.id, high.id]])
        }
        let pair = GPACalculator.summarize([high, low])
        XCTAssertEqual(pair.allAttempts?.gpa, Decimal(string: "2.5"))

        // Equal results need no decision, and exactly one of them counts.
        let same = GPACalculator.summarize([low, grade("DEMO", "2026-2027-1", "1")])
        XCTAssertTrue(same.unresolved.isEmpty)
        XCTAssertEqual(same.latestIDs.count, 1)
        XCTAssertEqual(same.latestAttempt?.count, 1)
        // A replacement wins its term. Its placeholder for “none” does not.
        let retake = grade("DEMO", "2026-2027-1", "2", .retake, replacing: "—")
        XCTAssertEqual(GPACalculator.summarize([high, retake, low]).latestIDs, [retake.id])
        let later = grade("DEMO", "2025-2026-2", "3", .makeup, replacing: "2026-2027-2")
        XCTAssertEqual(GPACalculator.summarize([later, high]).latestIDs, [later.id])
        // Rows without a code cannot be repeats of each other.
        let blank = [grade(" ", "2026-2027-1", "1"), grade("", "2026-2027-1", "4")]
        XCTAssertEqual(GPACalculator.summarize(blank).latestIDs, Set(blank.map(\.id)))
        // An unreadable semester leaves the course undecided instead of sorting text.
        let odd = GPACalculator.summarize([low, grade("DEMO", "2026秋", "4")])
        XCTAssertEqual(odd.unresolved.first?.count, 2)
        // Zero is a result. A missing point or credit is not.
        let zero = grade("ZERO", "2026-2027-1", "0")
        let mixed = GPACalculator.summarize([zero, grade("X", "2026-2027-1", credit: "0", "4"), grade("Y", "2026-2027-1", "")])
        XCTAssertEqual(mixed.latestIDs, [zero.id])
        XCTAssertEqual(mixed.allAttempts?.gpa, 0)
        XCTAssertEqual(mixed.skipped.count, 2)
    }

    func testSummaryOfTheLargestGradeListIsLinear() {
        func time(_ count: Int) -> Duration {
            let rows = (0..<count).map { grade("C\($0 / 2)", "2026-2027-1", "\($0 % 5)", $0 % 2 == 0 ? .regular : .retake) }
            return ContinuousClock().measure { XCTAssertEqual(GPACalculator.summarize(rows).latestIDs.count, count / 2) }
        }
        _ = time(64)
        // Eight times the rows may take far more than eight times as long on a busy machine, but not 64 times.
        XCTAssertLessThan(time(4_096), max(time(512) * 40, .milliseconds(400)))
    }

    func testRangesWithWordsAndSpaces() {
        let weeks: [(String, [Int]?)] = [
            ("1至3周", [1, 2, 3]), ("第 1 至 第 3 周", [1, 2, 3]), (" 1 - 3 周 ", [1, 2, 3]),
            ("1 2周", nil), ("26周", nil), ("0-3周", nil), ("1-26周", nil), ("另行通知", nil), ("1-3周,待定", nil), ("", nil)
        ]
        for (raw, expected) in weeks { XCTAssertEqual(ScheduleParser.teachingWeeks(raw), expected, raw) }
        XCTAssertEqual(ScheduleParser.parseSections("01-02,5,6,11-12"), [[1, 2], [5], [6], [11, 12]])
        XCTAssertEqual(ScheduleParser.parseSections(" 01 至 02 "), [[1, 2]])
        for raw in ["31", "1-31", "0-2", "1 2", "待定"] { XCTAssertNil(ScheduleParser.parseSections(raw), raw) }
        XCTAssertEqual(ScheduleParser.compact(" 1 - 2 节 3 4 "), "1-2节3 4")
    }

    func testImportRejectsSchoolRowsAndCountsClashesWithThem() throws {
        let term = "2026-2027-1"
        func course(_ name: String, _ source: CourseSource, id: UUID = UUID(), day: Int = 1) throws -> LocalCourse {
            try LocalCourse(id: id, name: name, day: day, startSection: 1, endSection: 2, weeksRaw: "1-8周",
                            parsedWeeks: Array(1...8), campus: .huangjiahu, termId: term, source: source)
        }
        func file(_ rows: [LocalCourse]) throws -> Data {
            try JSONEncoder().encode(ScheduleExportBundle(exportedAtISO8601: "2026-09-07T00:00:00Z", termId: term,
                                                          campus: .huangjiahu, courses: rows))
        }
        let school = try course("教务课", .schoolSynced)
        XCTAssertThrowsError(try ScheduleImportEngine.preview(data: file([course("甲", .manual), school]), existing: [],
                                                              targetTerm: term, campus: .huangjiahu)) {
            XCTAssertEqual($0 as? ScheduleImportEngine.Failure, .schoolRows)
        }
        // A copied identifier neither hides the new row nor merges it with the school's.
        let twin = try course("自己的课", .manual, id: school.id)
        let clear = try course("空闲的课", .manual, day: 2)
        let elsewhere = try LocalCourse(name: "别的学期", day: 2, startSection: 1, endSection: 2, weeksRaw: "1-8周",
                                        parsedWeeks: Array(1...8), campus: .huangjiahu, termId: "2025-2026-2",
                                        source: .schoolSynced)
        let preview = try ScheduleImportEngine.preview(data: file([twin, clear]), existing: [], school: [school, elsewhere],
                                                       targetTerm: term, campus: .huangjiahu)
        XCTAssertEqual(preview.newCount, 2)
        XCTAssertEqual(preview.duplicateCount, 0)
        XCTAssertEqual(preview.conflictingIDs, [twin.id])
        XCTAssertTrue(preview.courses.allSatisfy { $0.source == .imported })
    }

    func testMergedLessonsKeepRowsThatShareAnIdentifier() throws {
        let id = UUID()
        let rows = try [CourseSource.manual, .schoolSynced].map { source in
            try LocalCourse(id: id, name: "示例", day: 1, startSection: 11, endSection: 12, weeksRaw: "1", parsedWeeks: [1],
                            campus: .huangjiahu, termId: "2026-2027-1", source: source)
        }
        let lessons = TodayAgendaEngine.lessons(courses: rows, week: 1, day: 1,
                                                campusTimes: Array(repeating: ["08:00", "08:45"], count: 10))
        XCTAssertEqual(Set(lessons.map(\.id)).count, 2)
        // The campus publishes ten sections. Later ones never get an invented time.
        XCTAssertTrue(lessons.allSatisfy { $0.clockRange == nil && $0.status == .untimed && $0.hasConflict })
    }

    func testSchoolSyncReportShowsStagesAndNothingElse() async {
        let ring = DiagnosticsRingBuffer()
        let attempt = UUID()
        let sync = DiagnosticsEntry.SchoolSync(stage: .scheduleTemplate, reason: .repeatedHidden, httpStatus: 200,
                                               flags: [.form: true, .template: false], markers: [.previousRetained])
        for (action, outcome) in [(DiagnosticsEntry.Action.schoolTerms, DiagnosticsEntry.Outcome.success),
                                  (.schoolSchedule, .failure)] {
            await ring.append(DiagnosticsEntry(timestamp: Date(timeIntervalSince1970: 0), appVersion: "1.0",
                commitShort: "abcdef0", channel: .debug, osVersion: "17", action: action, outcome: outcome,
                durationMs: 5, requestId: attempt, schoolSync: outcome == .failure ? sync : nil))
        }
        let failure = await ring.report(outcome: .failure)
        XCTAssertTrue(failure.hasSuffix("""
            stage=scheduleTemplate reason=repeatedHidden status=200 form=present term=notChecked \
            explicitSelection=notChecked template=absent weekControl=notChecked weekLabel=notChecked grid=notChecked \
            gradeTable=notChecked result=previousRetained
            """), failure)
        let report = await ring.report()
        XCTAssertEqual(report.components(separatedBy: attempt.uuidString.prefix(8)).count, 3, report)
        for _ in 0..<200 {
            await ring.append(DiagnosticsEntry(timestamp: Date(timeIntervalSince1970: 0), appVersion: "1.0",
                commitShort: "abcdef0", channel: .debug, osVersion: "17", action: .launch, outcome: .success, durationMs: 0))
        }
        let later = await ring.report()
        XCTAssertFalse(later.contains("stage="))
    }

    func testLoginDiagnosticReportKeepsNamesSortedAndFiltersByOutcome() async {
        let ring = DiagnosticsRingBuffer()
        let details = DiagnosticsEntry.SchoolLogin(reasons: [.noAcademicCookie, .casExchange, .casLogin200],
            hostCount: 1, cookieNames: [.sourceTGC, .route, .javaSession])
        for action in [DiagnosticsEntry.Action.schoolLogin, .schoolRestore] {
            await ring.append(DiagnosticsEntry(timestamp: Date(timeIntervalSince1970: 0), appVersion: "1.0",
                commitShort: "abcdef0", channel: .debug, osVersion: "17", action: action,
                outcome: action == .schoolLogin ? .failure : .success, durationMs: 5, schoolLogin: details))
        }
        let failure = await ring.report(outcome: .failure)
        let success = await ring.report(outcome: .success)
        XCTAssertTrue(failure.hasSuffix("reason=noAcademicCookie|casExchange|casLogin200 hostCount=1 cookies=JSESSIONID,route,SOURCEID_TGC"))
        XCTAssertFalse(success.contains("cookies="))
        XCTAssertFalse(success.contains("reason="))
        await ring.clear()
        let cleared = await ring.report()
        XCTAssertTrue(cleared.isEmpty)
    }

    func testDiagnostics() async throws {
        let ring = DiagnosticsRingBuffer()
        let token = "FAKE_TOKEN_123"
        let student = "202612345678"
        for index in 0...200 {
            await ring.append(DiagnosticsEntry(timestamp: Date(timeIntervalSince1970: 0), appVersion: token,
                commitShort: student, channel: .debug, osVersion: student, action: .launch, outcome: .success,
                durationMs: index))
        }
        let entries = await ring.entries()
        XCTAssertEqual(entries.count, 200)
        XCTAssertEqual(entries.first?.durationMs, 1)
        let report = await ring.report()
        let repeated = await ring.report(outcome: .success)
        XCTAssertEqual(report, repeated)
        XCTAssertFalse(report.contains(token))
        XCTAssertFalse(report.contains(student))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(entries[0])) as? [String: Any])
        object["action"] = token
        XCTAssertThrowsError(try JSONDecoder().decode(DiagnosticsEntry.self, from: JSONSerialization.data(withJSONObject: object)))
        await ring.clear()
        let cleared = await ring.report()
        XCTAssertEqual(cleared, "")
    }
}
