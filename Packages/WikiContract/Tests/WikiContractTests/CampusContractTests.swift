import Foundation
import WikiContract
import XCTest

final class CampusContractTests: XCTestCase {
    // Read the actual app snapshot from this checkout. Never duplicate a test copy.
    private func resource<T: Decodable>(_ name: String) throws -> T {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../App/Resources/Data")
        let data = try Data(contentsOf: directory.appendingPathComponent("\(name).json"))
        return try JSONDecoder().decode(T.self, from: data)
    }

    func testNativeProjectionAndManifest() throws {
        let index: CampusNativeBundle = try resource("native-index")
        XCTAssertNil(index.navigationIcons)
        XCTAssertEqual(index.times["qingshan"]?.first, ["08:00", "08:45"])
        XCTAssertEqual(index.times["huangjiahu"]?.first, ["08:20", "09:05"])
        for day in index.times.values {
            XCTAssertEqual(day.count, 10)
            XCTAssertTrue(day.joined().allSatisfy(ContractValidator.isValidTime))
        }
        XCTAssertEqual(index.navigation.count, 12)
        XCTAssertEqual(index.navigation.flatMap(\.links).count, 78)
        XCTAssertEqual(index.articles.count, 29)
        XCTAssertEqual(index.places.count, 17)
        XCTAssertEqual(index.curricula.records.count, 333)
        XCTAssertEqual(index.curricula.collections.count, 4)
        XCTAssertEqual(index.curricula.records.filter(\.documents.isEmpty).count, 19)
        XCTAssertEqual(index.contests.mapValues(\.count), ["2024": 253, "2025": 224])
        let manifest: CurriculumManifest = try resource("curricula-manifest")
        XCTAssertEqual(manifest.count, 404)
        XCTAssertTrue(manifest.keys.allSatisfy(ContractValidator.isValidCurriculaFilename))
        XCTAssertTrue(manifest.values.allSatisfy { ContractValidator.isValidSHA256($0.sha256) && $0.bytes > 0 })
    }

    func testPublishedGuidesAndDirectories() throws {
        let guides: GuideBundle = try resource("guides")
        XCTAssertGreaterThanOrEqual(guides.guides.count, 6)
        XCTAssertTrue(guides.guides.contains { $0.route == "/campus/enrollment" && $0.title == "新生入学办理" })
        XCTAssertTrue(guides.guides.contains { $0.route == "/campus/anti-fraud" })
        XCTAssertEqual(Set(guides.guides.flatMap(\.blocks).map(\.kind)), Set(GuideBlock.Kind.allCases))
        for guide in guides.guides {
            XCTAssertEqual(guide.sourceURL, "https://wiki.wustacm.com" + guide.route)
            XCTAssertNotNil(guide.updated)
            XCTAssertFalse(guide.blocks.isEmpty)
            for block in guide.blocks where block.kind == .table {
                let columns = try XCTUnwrap(block.columns)
                let rows = try XCTUnwrap(block.rows)
                XCTAssertTrue(rows.allSatisfy { $0.count == columns.count })
            }
        }
        let majors: MajorsBundle = try resource("majors")
        XCTAssertEqual(majors.colleges.count, 22)
        XCTAssertEqual(majors.colleges.flatMap(\.majors).count, 76)
        XCTAssertTrue(majors.colleges.contains { $0.location == "待核实" && $0.teachingBuilding != nil })
        let coder: CoderBundle = try resource("coder")
        XCTAssertEqual(coder.labs.count, 21)
        XCTAssertEqual(coder.blogs.count, 7)
    }

    func testStrictDestinations() {
        let filename = String(repeating: "a0", count: 12) + ".pdf"
        for invalid in ["", filename + ".exe", "../" + filename, "file.pdf", filename.uppercased(),
                        filename + "#1", "%2F" + filename, " " + filename] {
            XCTAssertFalse(ContractValidator.isValidCurriculaFilename(invalid))
        }
        XCTAssertNotNil(ContractValidator.safeHTTPSURL("https://example.org/campus?q=1#section"))
        for invalid in ["http://example.org", "javascript:alert(1)", "//host", "/files/x", "https://",
                        "https://host:8000", "https://user@example.org", "https://a:b@host",
                        "https://example.org/a b", "https://example.org\\x", "https://a.org\n"] {
            XCTAssertNil(ContractValidator.safeHTTPSURL(invalid), invalid)
        }
    }

    func testTolerantFoodEnvelopes() throws {
        let decoder = JSONDecoder()
        let raw = """
        {"data":[{"id":5,"name":"示例","price":"2.50","unit":"份","rating":null,
         "tags":42,"extra":{"added":true},"cover":{"mediaId":"abc","displayUrl":"ignored"}},
         {"id":"alt","name":"备选","price":8,"unit":"","rating":4.25,"description":[]},
         {"id":"empty","price":"invalid"}]}
        """
        let dishes = try XCTUnwrap(decoder.decode(FoodEnvelope<[FoodDish]>.self, from: Data(raw.utf8)).data)
        XCTAssertEqual(dishes.map(\.id), ["5", "alt", "empty"])
        XCTAssertEqual(dishes.first?.price, 2.5)
        XCTAssertNil(dishes.first?.tags)
        XCTAssertEqual(dishes.first?.cover?.mediaId, "abc")
        XCTAssertNil(dishes[1].unit)
        XCTAssertEqual(dishes[1].rating, 4.25)
        XCTAssertNil(dishes[2].price)
        let error = Data(#"{"error":{"code":"FOOD_API_ERROR","message":"暂不可用","more":0}}"#.utf8)
        let response = try decoder.decode(FoodEnvelope<[FoodCanteen]>.self, from: error)
        XCTAssertNil(response.data)
        XCTAssertEqual(response.error?.code, "FOOD_API_ERROR")
        let canteen = try decoder.decode(FoodCanteen.self, from: Data(#"{"id":"a","shortName":"测试"}"#.utf8))
        XCTAssertEqual(canteen.name, "测试")
        let stall = try decoder.decode(FoodStall.self, from: Data(#"{"id":"a","openTime":{},"name":"档口"}"#.utf8))
        XCTAssertNil(stall.openTime)
    }
}
