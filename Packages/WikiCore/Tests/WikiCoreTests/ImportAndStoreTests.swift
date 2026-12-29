import Foundation
import WikiContract
import WikiCore
import XCTest

final class ImportAndStoreTests: XCTestCase {
    private let term = "2026-2027-1"
    private let stamp = "2026-09-07T01:00:00Z"
    private let lesson = #"{"name":" 示例 ","teacher":" 教师 ","day":1,"weeks":"1-8周(双)","sections":"1-2"}"#

    private func snapshot(_ rows: [String], provider: String = "wust", extra: String = "") -> Data {
        let json = """
        {"version":1,"fetchedAt":1788720000000,"expiresAt":1788730000000,
         "result":{"provider":"\(provider)","schoolYear":"2026-2027","semester":"1",
                   "lessons":[\(rows.joined(separator: ","))]\(extra)}}
        """
        return Data(json.utf8)
    }

    private func preview(_ data: Data, existing: [LocalCourse] = []) throws -> ScheduleImportPreview {
        try ScheduleImportEngine.preview(data: data, existing: existing, targetTerm: term, campus: .huangjiahu)
    }

    private func reject(_ data: Data, _ expected: ScheduleImportEngine.Failure,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try preview(data), file: file, line: line) {
            XCTAssertEqual($0 as? ScheduleImportEngine.Failure, expected, file: file, line: line)
        }
    }

    func testNativeV1AndRepeatedImport() throws {
        let row = try LocalCourse(name: "课程", day: 4, startSection: 3, endSection: 4, weeksRaw: "1-3",
                                  parsedWeeks: [1, 2, 3], campus: .qingshan, termId: term, colorToken: "teal",
                                  note: "合成示例", source: .imported)
        let bundle = ScheduleExportBundle(exportedAtISO8601: stamp, termId: term, campus: .qingshan, courses: [row])
        let data = try JSONEncoder().encode(bundle)
        let first = try preview(data)
        XCTAssertEqual(first.courses, [row])
        XCTAssertEqual(first.targetTerm, term)
        XCTAssertEqual(first.sourceTerm, term)
        XCTAssertEqual(first.duplicateCount, 0)
        XCTAssertEqual(first.unconfirmedCount, 0)
        XCTAssertEqual(first.conflictCount, 0)
        let second = try preview(data, existing: first.courses)
        XCTAssertEqual(second.duplicateCount, 1)
        XCTAssertEqual(second.newCount, 0)
        let spring = try ScheduleImportEngine.preview(data: data, existing: first.courses,
                                                      targetTerm: "2026-2027-2", campus: .qingshan)
        XCTAssertEqual(spring.courses.first?.termId, "2026-2027-2")
        XCTAssertNotEqual(spring.courses.first?.id, row.id)
        let springAgain = try ScheduleImportEngine.preview(data: data, existing: first.courses + spring.courses,
                                                           targetTerm: "2026-2027-2", campus: .qingshan)
        XCTAssertEqual(springAgain.duplicateCount, 1)
        let future = ScheduleExportBundle(schemaVersion: 2, exportedAtISO8601: stamp, termId: term,
                                          campus: .qingshan, courses: [row])
        reject(try JSONEncoder().encode(future), .unsupportedVersion)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields["session_id"] = "synthetic"
        reject(try JSONSerialization.data(withJSONObject: fields), .credentials)
    }

    func testWebPreviewDeduplicatesNewAndExistingAndCountsConflictsOnce() throws {
        let first = try preview(snapshot([lesson, lesson, #"{"name":"B","day":1,"weeks":[2,4],"start":2,"length":2}"#,
                                           #"{"name":"C","day":1,"weeks":[1,3],"sections":[1,2]}"#]))
        XCTAssertEqual(first.sourceTerm, term)
        XCTAssertEqual(first.courses.map(\.name), ["示例", "B", "C"])
        XCTAssertEqual(first.courses.first?.teacher, "教师")
        XCTAssertEqual(first.courses.first?.parsedWeeks, [2, 4, 6, 8])
        XCTAssertEqual(first.courses.first?.source, .imported)
        XCTAssertEqual(first.courses[1].endSection, 3)
        XCTAssertEqual(first.courses[2].endSection, 2)
        XCTAssertEqual(first.duplicateCount, 1)
        XCTAssertEqual(first.conflictCount, 2)
        let again = try preview(snapshot([lesson, #"{"name":"D","day":1,"weeks":"2","sections":"3"}"#]),
                                existing: first.courses)
        XCTAssertEqual(again.duplicateCount, 1)
        XCTAssertEqual(again.newCount, 1)
        XCTAssertEqual(again.conflictCount, 1)
    }

    func testUnknownWeeksAndSectionsStayPendingAndDisjointMeetingsSplit() throws {
        let rows = [#"{"name":"A","day":2,"weeksRaw":"实验周","sectionsRaw":"3-4"}"#,
                    #"{"name":"B","day":2,"weeksRaw":"1-4","sectionsRaw":"待定"}"#,
                    #"{"name":"C","day":2,"weeksRaw":"1-4","sectionsRaw":"第1-2，5-6节"}"#,
                    #"{"name":"D","day":2,"weeksRaw":"1-4","start":30,"length":999999999}"#]
        let result = try preview(snapshot(rows))
        XCTAssertEqual(result.newCount, 5)
        XCTAssertEqual(result.unconfirmedCount, 3)
        XCTAssertEqual(result.unconfirmedCourses.map(\.name), ["A", "B", "D"])
        XCTAssertEqual(result.courses.map(\.startSection), [3, 0, 1, 5, 0])
        XCTAssertEqual(result.courses.first?.weeksRaw, "实验周")
        XCTAssertEqual(result.courses[1].sectionsRaw, "待定")
        XCTAssertEqual(result.conflictCount, 0)
    }

    func testCredentialRejectionIsRecursiveCaseAndSeparatorInsensitive() throws {
        for key in ["access_token", "refreshToken", "PassWord", "SESSION-id", "credentials",
                    "api_key", "Cookie", "AUTHORIZATION", "studentId", "学号"] {
            reject(snapshot([lesson], extra: ",\"extra\":[{\"\(key)\":\"synthetic\"}]"), .credentials)
        }
        let result = try preview(snapshot([lesson], extra: #","unknown":{"ignored":"synthetic","author":"synthetic"}"#))
        XCTAssertEqual(result.newCount, 1)
        XCTAssertFalse(String(describing: result).contains("synthetic"))
    }

    func testRejectProviderMalformedAndOversizedData() throws {
        reject(snapshot([lesson], provider: "other"), .unsupportedProvider)
        reject(snapshot([#"{"name":"A","day":0}"#]), .invalidFile)
        reject(Data("{".utf8), .invalidFile)
        reject(Data(repeating: 32, count: 2_000_001), .tooLarge)
        reject(snapshot(Array(repeating: lesson, count: 2_001)), .tooManyLessons)
        reject(snapshot(Array(repeating: #"{"name":"A","day":1,"sections":"1,3"}"#, count: 1_001)), .tooManyLessons)
        var edge = snapshot([lesson])
        edge.append(Data(repeating: 32, count: 2_000_000 - edge.count))
        XCTAssertEqual(try preview(edge).newCount, 1)
    }

    func testValidLessonLimitAndHighSectionConflicts() throws {
        let rows = (0..<2_000).map { index in
            #"{"name":"课\#(index)","day":7,"weeks":"第25周","sections":"30"}"#
        }
        let full = try preview(snapshot(rows))
        XCTAssertEqual(full.newCount, ScheduleImportEngine.maxLessons)
        XCTAssertEqual(full.conflictCount, 2_000)
        XCTAssertEqual(full.unconfirmedCount, 0)
        XCTAssertEqual(full.courses.first?.parsedWeeks, [25])
    }

    func testNativeDerivedWeeksCannotOverrideUnparsedInput() throws {
        let mismatched = try LocalCourse(name: "实验", day: 7, startSection: 3, endSection: 4,
                                          weeksRaw: "另行通知", parsedWeeks: [1], campus: .qingshan, termId: term)
        let bundle = ScheduleExportBundle(exportedAtISO8601: stamp, termId: term, campus: .qingshan,
                                          courses: [mismatched])
        let result = try preview(JSONEncoder().encode(bundle))
        XCTAssertEqual(result.unconfirmedCount, 1)
        XCTAssertEqual(result.courses.first?.weeksRaw, "另行通知")
        XCTAssertNil(result.courses.first?.parsedWeeks)
    }

    func testDualModeGradeSummaryAndSkipReasons() throws {
        func row(_ code: String, _ credit: String, _ point: String, _ kind: GradeAttemptType = .regular) -> LocalGradeEntry {
            LocalGradeEntry(term: term, code: code, name: "示例成绩", credit: credit, point: point, attemptType: kind)
        }
        let entries = [row("X", "2", "2.5"), row("X", "2", "3.5", .retake), row("Y", "1", "2"),
                       row("Z", "0", "3"), row("Q", "2", "合格"), row("R", "-", "-")]
        let summary = GPACalculator.summarize(entries)
        XCTAssertEqual(summary.allAttempts?.gpa, Decimal(string: "2.8"))
        XCTAssertEqual(summary.allAttempts?.count, 3)
        XCTAssertEqual(summary.allAttempts?.credits, 5)
        XCTAssertEqual(summary.latestAttempt?.gpa, 3)
        XCTAssertEqual(summary.latestAttempt?.count, 2)
        XCTAssertEqual(summary.latestAttempt?.credits, 3)
        XCTAssertEqual(summary.latestAttempt?.skipped, 3)
        XCTAssertEqual(summary.skipped[entries[3].id], .invalidCredit)
        XCTAssertEqual(summary.skipped[entries[4].id], .invalidPoint)
        XCTAssertEqual(summary.skipped[entries[5].id], .invalidCreditAndPoint)
        XCTAssertNil(GPACalculator.summarize([row("X", "1", "2"), row("X", "1", "3")]).latestAttempt)
        XCTAssertEqual(GPACalculator.summarize([row("", "1", "2"), row("", "1", "3")]).latestAttempt?.count, 2)
    }

    func testAtomicStoreRoundTripAndNonDestructiveRecovery() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let rows = [LocalGradeEntry(term: term, code: "DEMO", name: "示例", credit: "2.5", point: "3.5")]
        try LocalStoreCodec.write([LocalGradeEntry](), to: file)
        try LocalStoreCodec.write(rows, to: file)
        XCTAssertEqual(try LocalStoreCodec.decode([LocalGradeEntry].self, from: Data(contentsOf: file)), rows)
        for text in ["{", "{}", #"{"schemaVersion":1,"updatedAtISO8601":"bad","payload":[]}"#,
                     #"{"schemaVersion":1,"updatedAtISO8601":"2026-09-07T01:00:00Z","payload":[{}]}"#] {
            let bad = Data(text.utf8)
            try bad.write(to: file)
            let recovered = LocalStoreCodec.recover(from: try Data(contentsOf: file), fallback: [LocalGradeEntry]())
            XCTAssertEqual(recovered.failure, .corruptData)
            XCTAssertTrue(recovered.value.isEmpty)
            XCTAssertEqual(try Data(contentsOf: file), bad)
        }
        let future = LocalStoreCodec.recover(from: Data(#"{"schemaVersion":2}"#.utf8), fallback: rows)
        XCTAssertEqual(future.failure, .unsupportedVersion(2))
        XCTAssertEqual(future.value, rows)
    }
}
