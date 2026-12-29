import Foundation
import XCTest
import WikiContract

final class ContractTests: XCTestCase {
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
