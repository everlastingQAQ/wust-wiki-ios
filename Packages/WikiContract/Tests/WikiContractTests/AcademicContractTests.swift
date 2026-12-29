import Foundation
import WikiContract
import XCTest

final class AcademicContractTests: XCTestCase {
    func testSyncedSourceAndLegacyGradeCompatibility() throws {
        let row = try LocalCourse(name: "合成课程", day: 2, startSection: 1, endSection: 2,
                                  weeksRaw: "待定", parsedWeeks: nil, campus: .qingshan,
                                  termId: "2026-2027-1", source: .schoolSynced)
        let decoded = try JSONDecoder().decode(LocalCourse.self, from: JSONEncoder().encode(row))
        XCTAssertEqual(decoded.source, .schoolSynced)
        XCTAssertTrue(decoded.needsConfirmation)
        let grade = LocalGradeEntry(term: "2026-2027-1", code: "EX", name: "示例", credit: "1", point: "2")
        let legacy = try JSONEncoder().encode(grade)
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("replacementTerm"))
        XCTAssertEqual(try JSONDecoder().decode(LocalGradeEntry.self, from: legacy), grade)
    }

    private let stamp = "2026-09-07T01:00:00Z"
    private let term = "2026-2027-1"

    func testBundleRoundTripKeepsRawFieldsAndSource() throws {
        let row = try LocalCourse(name: "微积分", teacher: "示例教师", location: "示例教室", day: 1,
                                  startSection: 1, endSection: 2, weeksRaw: "1,3,1周", parsedWeeks: [1, 3, 1],
                                  sectionsRaw: "第1-2节", campus: .qingshan, termId: term, colorToken: "teal",
                                  note: "合成记录", source: .imported)
        XCTAssertEqual(row.parsedWeeks, [1, 3])
        XCTAssertFalse(row.needsConfirmation)
        let bundle = ScheduleExportBundle(exportedAtISO8601: stamp, termId: term, campus: .qingshan, courses: [row])
        let data = try JSONEncoder().encode(bundle)
        XCTAssertEqual(try JSONDecoder().decode(ScheduleExportBundle.self, from: data), bundle)
    }

    func testMissingOrInvalidTimingRemainsEditable() throws {
        for weeks in [nil, [], [0], [-1], [26], [Int.max]] as [[Int]?] {
            let row = try LocalCourse(name: "课程", day: 3, startSection: 3, endSection: 3, weeksRaw: "另行通知",
                                      parsedWeeks: weeks, campus: .huangjiahu, termId: term, colorToken: "unknown")
            XCTAssertEqual(row.colorToken, "blue")
            XCTAssertEqual(row.weeksRaw, "另行通知")
            XCTAssertNil(row.parsedWeeks)
            XCTAssertTrue(row.needsConfirmation)
            XCTAssertEqual(try JSONDecoder().decode(LocalCourse.self, from: JSONEncoder().encode(row)), row)
        }
        for (start, end) in [(0, 1), (2, 1), (1, 31), (Int.max, Int.min)] {
            let row = try LocalCourse(name: "课程", day: 7, startSection: start, endSection: end, weeksRaw: "1",
                                      parsedWeeks: [1], sectionsRaw: "待定", campus: .qingshan, termId: term)
            XCTAssertFalse(row.hasValidSections)
            XCTAssertTrue(row.needsConfirmation)
            XCTAssertEqual(row.sectionsRaw, "待定")
        }
        for day in [0, 8, Int.min] {
            XCTAssertThrowsError(try LocalCourse(name: "示例", day: day, startSection: 1, endSection: 2, weeksRaw: "1",
                                                 parsedWeeks: [1], campus: .huangjiahu, termId: term))
        }
    }

    func testWebSnapshotOnlyProjectsKnownFields() throws {
        let json = """
        {"version":"1","fetchedAt":1788720000000,"expiresAt":null,"token":"synthetic","unknown":{},
         "result":{"provider":"wust","schoolYear":"2026-2027","semester":1,"notes":"提醒",
         "lessons":[{"courseName":"示例课程","teacherName":"示例教师","weekday":"1","weeks":[1,3],
                     "sections":[1,2],"room":"示例教室","password":"synthetic"}]}}
        """
        let snapshot = try JSONDecoder().decode(WebScheduleSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snapshot.version, 1)
        XCTAssertEqual(snapshot.fetchedAt, "1788720000000")
        XCTAssertNil(snapshot.expiresAt)
        XCTAssertEqual(snapshot.result.semester, "1")
        XCTAssertEqual(snapshot.result.notes, ["提醒"])
        let lesson = try XCTUnwrap(snapshot.result.lessons.first)
        XCTAssertEqual(lesson.name, "示例课程")
        XCTAssertEqual(lesson.day, 1)
        XCTAssertEqual(lesson.weeksRaw, "1,3")
        XCTAssertEqual(lesson.sectionsRaw, "1,2")
        XCTAssertFalse(String(describing: snapshot).contains("synthetic"))
    }

    func testGradeAndOverrideEnvelopeRoundTrip() throws {
        let entries = GradeAttemptType.allCases.map {
            LocalGradeEntry(term: term, code: "DEMO", name: "合成成绩", credit: "2.5", point: "3.25",
                            attemptType: $0, scoreText: "示例", note: "仅供测试")
        }
        let archive = PersistedStoreEnvelope(updatedAtISO8601: stamp, payload: entries)
        let decoded = try JSONDecoder().decode(PersistedStoreEnvelope<[LocalGradeEntry]>.self,
                                                from: JSONEncoder().encode(archive))
        XCTAssertEqual(decoded.schemaVersion, 1)
        XCTAssertEqual(decoded.updatedAtISO8601, stamp)
        XCTAssertEqual(decoded.payload, entries)
        let termOverride = UserTermOverride(termId: term, week1Monday: "2026-09-07", updatedAtISO8601: stamp)
        XCTAssertEqual(try JSONDecoder().decode(UserTermOverride.self, from: JSONEncoder().encode(termOverride)), termOverride)
    }
}
