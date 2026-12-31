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
