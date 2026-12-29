import Foundation
import WikiContract
import WikiCore
import XCTest

final class CampusTests: XCTestCase {
    private func catalog() throws -> CampusCatalog {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        return try CampusCatalog(directory: url.appendingPathComponent("../../../../App/Resources/Data"))
    }

    func testSectionCountsAndRanking() throws {
        let data = try catalog()
        let engine = data.search
        let counts: [CampusSection: Int] = [
            .guides: data.guides.guides.count, .navigation: 78, .curricula: 337,
            .contests: 477, .majors: 98, .places: 17, .coder: 28
        ]
        for section in CampusSection.allCases {
            let items = engine.results(in: section)
            XCTAssertEqual(items.count, counts[section])
            XCTAssertEqual(Set(items.map(\.id)).count, items.count)
        }
        XCTAssertTrue(engine.search(" \n\t").isEmpty)
        let library = engine.results(in: .navigation, query: " 图 书 馆 ")
        XCTAssertEqual(library.first?.title, "图书馆")
        XCTAssertTrue(library.contains { $0.title == "座位预约" })
        XCTAssertEqual(engine.results(in: .navigation, query: " cNk I ").first?.title, "电子资源")
        XCTAssertEqual(engine.results(in: .coder, query: "ac m").first?.title, "ACM俱乐部")
        XCTAssertEqual(engine.results(in: .majors, query: "金材").first?.title, "金属材料工程")
        let groups = engine.search("入 学")
        XCTAssertEqual(groups.first?.id, .guides)
        XCTAssertEqual(groups.first?.results.first?.title, "新生入学办理")
        XCTAssertEqual(engine.results(in: .guides, query: "收货密令").first?.id, "/life/delivery")
        XCTAssertTrue(engine.results(in: .guides, query: "邮政编码").contains { $0.id == "/campus" })
        for campus in ["青山", "黄家湖"] {
            XCTAssertTrue(engine.results(in: .places, query: campus).contains { $0.title.contains(campus + "校区") })
        }
        for path in ["/tools/dorm", "/services/laundry", "/services/shuttle", "/tools/dorm#info",
                     "/services/shuttle?from=x", "//example.org", "/a/../b", "javascript:demo",
                     "https://wiki.wustacm.com/services/shuttle#time", "/%74ools/dorm"] {
            XCTAssertNil(CampusSearchEngine.navigationURL(path))
        }
        XCTAssertEqual(CampusSearchEngine.navigationURL("/campus")?.host, "wiki.wustacm.com")
    }

    func testDistinctContestEditionsAndEmptyPlans() throws {
        let engine = try catalog().search
        let contests = engine.results(in: .contests)
        XCTAssertEqual(contests.first { $0.id == "2024-7" }?.title, "中国大学生工程实践与创新能力大赛")
        XCTAssertEqual(contests.first { $0.id == "2025-7" }?.title, "全国大学生职业生涯规划大赛")
        let records = engine.results(in: .curricula, query: "功能材料")
        guard case let .record(record) = records.first?.destination else { return XCTFail("Missing plan") }
        XCTAssertTrue(record.documents.isEmpty)
        let schemes = engine.results(in: .curricula, query: "矿业工程学术学位博士研究生培养方案")
        XCTAssertTrue(schemes.contains { if case .collection = $0.destination { return true }; return false })
    }

    func testEveryManifestDownloadAndWebReference() throws {
        let data = try catalog()
        let curricula = data.native.curricula
        var files: Set<String> = []
        var web = 0
        for document in curricula.records.flatMap(\.documents) {
            if document.format == "网页" {
                web += 1
                XCTAssertThrowsError(try CurriculumDownloadSpec(document: document, manifest: data.manifest))
                XCTAssertNotNil(ContractValidator.safeHTTPSURL(document.url))
                continue
            }
            let spec = try CurriculumDownloadSpec(document: document, manifest: data.manifest)
            XCTAssertEqual(spec.url.absoluteString, "https://wiki.wustacm.com" + document.url)
            XCTAssertEqual(spec.localFilename, spec.sha256 + "." + document.format.lowercased())
            let restored = try CurriculumDownloadSpec(storedFilename: spec.localFilename, manifest: data.manifest)
            XCTAssertEqual(restored.url, spec.url)
            files.insert(spec.url.lastPathComponent)
        }
        for collection in curricula.collections {
            let spec = try CurriculumDownloadSpec(collection: collection, manifest: data.manifest)
            XCTAssertTrue(spec.isPDF)
            XCTAssertTrue(collection.schemes.allSatisfy { $0.pdfPage > 0 })
            files.insert(spec.url.lastPathComponent)
        }
        XCTAssertEqual(web, 13)
        XCTAssertEqual(files, Set(data.manifest.keys))
    }

    func testCurriculumURLAndIntegrityRejections() throws {
        let data = try catalog()
        let first = try XCTUnwrap(data.native.curricula.records.first?.documents.first)
        let spec = try CurriculumDownloadSpec(document: first, manifest: data.manifest)
        XCTAssertNoThrow(try spec.verify(bytes: spec.bytes, sha256: spec.sha256))
        XCTAssertThrowsError(try spec.verify(bytes: spec.bytes + 1, sha256: spec.sha256)) {
            XCTAssertEqual($0 as? CurriculumDownloadSpec.Failure, .incorrectSize)
        }
        for badHash in ["", spec.sha256.uppercased(), String(repeating: "0", count: 64)] {
            XCTAssertThrowsError(try spec.verify(bytes: spec.bytes, sha256: badHash))
        }
        let filename = spec.url.lastPathComponent
        let stale = String(spec.sha256.prefix(24)) + String(repeating: "f", count: 40) + ".pdf"
        for name in ["../" + spec.localFilename, stale, spec.localFilename + ".exe", filename] {
            XCTAssertThrowsError(try CurriculumDownloadSpec(storedFilename: name, manifest: data.manifest))
        }
        for path in ["/files/curricula/../" + filename, "/files/curricula/%2e%2e/" + filename,
                     "/files/curricula/中文.pdf", "/files/curricula/%2F" + filename, first.url + "?part=1",
                     first.url + "#4", "//other/" + filename, "https://wiki.wustacm.com" + first.url] {
            XCTAssertThrowsError(try CurriculumDownloadSpec(url: path, manifest: data.manifest))
        }
        XCTAssertThrowsError(try CurriculumDownloadSpec(url: first.url, manifest: [:])) {
            XCTAssertEqual($0 as? CurriculumDownloadSpec.Failure, .missingEntry)
        }
        let other = try XCTUnwrap(data.manifest.first { $0.key != filename }?.value)
        XCTAssertThrowsError(try CurriculumDownloadSpec(url: first.url, manifest: [filename: other])) {
            XCTAssertEqual($0 as? CurriculumDownloadSpec.Failure, .invalidDigest)
        }
    }
}
