import Foundation
import XCTest
import WikiContract

final class ContractTests: XCTestCase {
    func testSchoolLoginDetailsAreBoundedAndRejectFreeText() throws {
        let details = DiagnosticsEntry.SchoolLogin(reasons: [.browserComplete, .noAcademicCookie, .noAcademicCookie],
            hostCount: 2, cookieNames: [.route, .serverID, .academic])
        XCTAssertEqual(details.reasons, [.browserComplete, .noAcademicCookie])
        XCTAssertEqual(details.cookieNames.map(\.rawValue), ["bzb_jsxsd", "route", "SERVERID"])
        let entry = DiagnosticsEntry(timestamp: Date(timeIntervalSince1970: 0), appVersion: "1", commitShort: "abcdef1",
            channel: .debug, osVersion: "17", action: .schoolLogin, outcome: .failure, durationMs: 5, schoolLogin: details)
        let data = try JSONEncoder().encode(entry)
        let decoder = JSONDecoder()
        XCTAssertEqual(try decoder.decode(DiagnosticsEntry.self, from: data).schoolLogin, details)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var fields = try XCTUnwrap(object["schoolLogin"] as? [String: Any])
        for key in ["reasons", "cookieNames"] {
            var invalid = fields
            invalid[key] = ["202499990001=untrusted"]
            object["schoolLogin"] = invalid
            XCTAssertThrowsError(try decoder.decode(DiagnosticsEntry.self, from: JSONSerialization.data(withJSONObject: object)))
        }
        fields["hostCount"] = 202499990001
        object["schoolLogin"] = fields
        let clamped = try decoder.decode(DiagnosticsEntry.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(clamped.schoolLogin?.hostCount, 0)
        object["action"] = "launch"
        XCTAssertNil(try decoder.decode(DiagnosticsEntry.self, from: JSONSerialization.data(withJSONObject: object)).schoolLogin)
        object.removeValue(forKey: "schoolLogin")
        XCTAssertNil(try decoder.decode(DiagnosticsEntry.self, from: JSONSerialization.data(withJSONObject: object)).schoolLogin)
    }

    func testSchoolSyncDetailsAcceptOnlyListedCodes() throws {
        typealias Sync = DiagnosticsEntry.SchoolSync
        let details = Sync(stage: .scheduleTemplate, reason: .repeatedHidden, httpStatus: 200,
                           flags: [.form: true, .template: false], markers: [.previousRetained, .displayTermDiffers])
        XCTAssertEqual(details.presence(.form), .present)
        XCTAssertEqual(details.presence(.template), .absent)
        XCTAssertEqual(details.presence(.grid), .notChecked)
        func entry(_ action: DiagnosticsEntry.Action, _ sync: Sync) -> DiagnosticsEntry {
            DiagnosticsEntry(timestamp: Date(timeIntervalSince1970: 0), appVersion: "1", commitShort: "abcdef1",
                             channel: .debug, osVersion: "17", action: action, outcome: .failure, durationMs: 5,
                             schoolSync: sync)
        }
        let decoder = JSONDecoder()
        func decode(_ object: [String: Any]) throws -> DiagnosticsEntry {
            try decoder.decode(DiagnosticsEntry.self, from: JSONSerialization.data(withJSONObject: object))
        }
        for action in [DiagnosticsEntry.Action.schoolTerms, .schoolSchedule, .schoolGrades, .schoolRestore] {
            let data = try JSONEncoder().encode(entry(action, details))
            XCTAssertEqual(try decoder.decode(DiagnosticsEntry.self, from: data).schoolSync, details)
        }
        for action in [DiagnosticsEntry.Action.launch, .schoolLogin, .saveCourse] {
            XCTAssertNil(entry(action, details).schoolSync)
        }
        for status in [-1, 0, 99, 600, 202499990001] { XCTAssertNil(Sync(stage: .termGet, httpStatus: status).httpStatus) }

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(entry(.schoolTerms, details)))
                                   as? [String: Any])
        let fields = try XCTUnwrap(object["schoolSync"] as? [String: Any])
        let secret = "学号202499990001 https://example.invalid/?xnxq01id=2026-2027-1"
        for (key, value) in [("stage", secret as Any), ("reason", secret), ("markers", [secret]), ("present", [secret]),
                             ("absent", [secret])] {
            var invalid = fields
            invalid[key] = value
            object["schoolSync"] = invalid
            XCTAssertThrowsError(try decode(object), key)
        }
        // An unknown field is dropped, and a value out of range is not kept.
        var extended = fields
        extended["detail"] = secret
        extended["httpStatus"] = 202499990001
        object["schoolSync"] = extended
        object["url"] = secret
        let cleaned = try decode(object)
        XCTAssertNil(cleaned.schoolSync?.httpStatus)
        let text = String(decoding: try JSONEncoder().encode(cleaned), as: UTF8.self)
        for part in ["202499990001", "example.invalid", "2026-2027", "学号"] { XCTAssertFalse(text.contains(part), part) }
        // The action decides, also for a file edited by hand.
        object["action"] = "launch"
        XCTAssertNil(try decode(object).schoolSync)
    }

    func testCourseRowsOfDifferentOriginsKeepSeparateIdentities() throws {
        let id = UUID()
        let rows = try [CourseSource.manual, .imported, .schoolSynced].map { source in
            try LocalCourse(id: id, name: "示例", day: 1, startSection: 1, endSection: 2, weeksRaw: "1", parsedWeeks: [1],
                            campus: .huangjiahu, termId: "2026-2027-1", source: source)
        }
        XCTAssertEqual(Set(rows.map(\.id)).count, 1)
        XCTAssertEqual(Set(rows.map(\.rowID)).count, 3)
    }

    func testIndex() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "native", withExtension: "json"))
        let index = try JSONDecoder().decode(NativeIndex.self, from: Data(contentsOf: url))
        XCTAssertEqual(index.articles["/sample"]?.unlisted, true)
        XCTAssertNil(index.articles["/empty"]?.unlisted)
        XCTAssertEqual(index.homeEntries.first?.pending, true)
        XCTAssertNil(index.contests["2025"]?.first?.audience)
        XCTAssertNil(index.curricula.records.first?.documents.first?.page)
        XCTAssertEqual(index.curricula.collections.first?.schemes.first?.pdfPage, 2)
        XCTAssertNil(index.navigation.first?.links.first?.keywords)
    }

    func testIndependentCoderArrays() throws {
        let lab = """
        [{"id":"demo","name":"示例","qq":"","join":"","belong":"","tags":"Swift",
          "addr":"","github":"","website":"","plan":"","note":""}]
        """
        let blog = """
        [{"archs":["iOS"],"author":"示例","title":"","desc":"","comment":"","grade":"",
          "belong":"","tags":"","link":"","avatar":"","error":"","feed":"","github":"","qq":""}]
        """
        let labs = try JSONDecoder().decode([LabEntry].self, from: Data(lab.utf8))
        let blogs = try JSONDecoder().decode([BlogEntry].self, from: Data(blog.utf8))
        XCTAssertEqual(labs.first?.tags, "Swift")
        XCTAssertEqual(blogs.first?.archs, ["iOS"])
    }

    func testManifest() throws {
        let hash = String(repeating: "a0", count: 32)
        func decode(_ value: String, _ bytes: Int) throws -> CurriculumManifest {
            let json = #"{"test":{"path":"test","sha256":"\#(value)","bytes":\#(bytes)}}"#
            return try JSONDecoder().decode(CurriculumManifest.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try decode(hash, 1)["test"]?.bytes, 1)
        XCTAssertThrowsError(try decode(hash.uppercased(), 1))
        XCTAssertThrowsError(try decode(hash + "0", 1))
        XCTAssertThrowsError(try decode(hash, 0))
        XCTAssertThrowsError(try decode(hash, -1))
    }

    func testImportedCourseValidation() throws {
        let course = try LocalCourse(name: "示例", teacher: "", location: "", day: 7,
                                     startSection: 1, endSection: 3, weeksRaw: "2,1,2", parsedWeeks: [2, 1, 2],
                                     campus: .huangjiahu, termId: "2026-2027-1")
        let data = try JSONEncoder().encode(course)
        let decoded = try JSONDecoder().decode(LocalCourse.self, from: data)
        XCTAssertEqual(decoded.id, course.id)
        XCTAssertEqual(decoded.parsedWeeks, [1, 2])
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["day"] = 8
        let invalid = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try JSONDecoder().decode(LocalCourse.self, from: invalid))
    }

    func testValidation() {
        XCTAssertTrue(["00:00", "23:59"].allSatisfy(ContractValidator.isTime))
        for invalid in ["24:00", "12:60", "0:01", "+1:02", "07-01"] {
            XCTAssertFalse(ContractValidator.isTime(invalid))
        }
        XCTAssertTrue((1...7).allSatisfy(ContractValidator.isDay))
        XCTAssertFalse(ContractValidator.isDay(0))
        XCTAssertFalse(ContractValidator.isDay(8))
    }
}
