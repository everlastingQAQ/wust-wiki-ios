import XCTest
import WikiCore
import WikiContract
@testable import WUSTWiki

final class AppTests: XCTestCase {
    @MainActor
    func testOfflineStore() async throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-07T09:00:00+08:00"))
        let store = AppStore(now: now, isUITest: true)
        XCTAssertEqual(store.terms?.terms.count, 2)
        XCTAssertEqual(store.teachingWeek, .unconfirmed(termId: "2026-2027-1"))
        let today = store.sampleCourses(for: .huangjiahu)
        XCTAssertEqual(today.map(\.day), [1, 1])
        XCTAssertEqual(today.first?.campus, Campus.huangjiahu.rawValue)
        XCTAssertEqual(store.period(for: try XCTUnwrap(today.first)), "08:20–10:00")
        let qingshan = try XCTUnwrap(store.sampleCourses(for: .qingshan).first)
        XCTAssertEqual(store.period(for: qingshan), "08:00–09:40")
        XCTAssertTrue(store.food is MockFoodService)
        XCTAssertEqual(store.sampleGPA, 3)
        await store.logLaunch()
        let entries = await store.diagnostics.entries()
        XCTAssertEqual(entries.map(\.action), [.loadTerms, .loadBundle])
        XCTAssertTrue(entries.allSatisfy { $0.outcome == .success })
        XCTAssertEqual(entries.first?.outcome, .success)
        XCTAssertEqual(entries.first?.channel, store.channel)
        XCTAssertEqual(entries.first?.action, .loadTerms)
    }

    func testFiveAppResources() throws {
        for name in ["native-index", "curricula-manifest", "majors", "coder", "guides"] {
            XCTAssertNotNil(Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Data"), name)
        }
        let index = try XCTUnwrap(Bundle.main.url(forResource: "native-index", withExtension: "json",
                                                  subdirectory: "Data"))
        let catalog = try CampusCatalog(directory: index.deletingLastPathComponent())
        XCTAssertEqual(catalog.native.curricula.records.count, 333)
        XCTAssertEqual(catalog.native.curricula.collections.count, 4)
        XCTAssertEqual(catalog.native.curricula.records.filter(\.documents.isEmpty).count, 19)
        XCTAssertEqual(catalog.manifest.count, 404)
        XCTAssertEqual(catalog.native.contests.mapValues(\.count), ["2024": 253, "2025": 224])
        XCTAssertEqual(catalog.native.navigation.count, 12)
        XCTAssertEqual(catalog.native.navigation.flatMap(\.links).count, 78)
        XCTAssertEqual(catalog.native.places.count, 17)
        XCTAssertEqual(catalog.majors.colleges.count, 22)
        XCTAssertEqual(catalog.majors.colleges.flatMap(\.majors).count, 76)
        XCTAssertEqual(catalog.coder.labs.count, 21)
        XCTAssertEqual(catalog.coder.blogs.count, 7)
        XCTAssertGreaterThanOrEqual(catalog.guides.guides.count, 6)
        XCTAssertEqual(catalog.search.search("入学").first?.results.first?.title, "新生入学办理")
    }

    func testPhysicalPageNumbers() {
        let url = URL(fileURLWithPath: "/test.pdf")
        for (page, expected) in [(nil, nil), (0, nil), (1, 0), (5, 4), (6, nil)] as [(Int?, Int?)] {
            let file = CurriculumReading(title: "示例", url: url, pdfPage: page)
            XCTAssertEqual(file.pageIndex(pageCount: 5), expected)
        }
    }

    func testAnonymousSessionPolicies() {
        for session in [AnonymousSession.food, AnonymousSession.media, AnonymousSession.curricula] {
            let config = session.configuration
            XCTAssertFalse(config.httpShouldSetCookies)
            XCTAssertNil(config.httpCookieStorage)
            XCTAssertNil(config.urlCredentialStorage)
            XCTAssertNil(config.urlCache)
            XCTAssertEqual(config.httpCookieAcceptPolicy, .never)
            XCTAssertEqual(config.requestCachePolicy, .reloadIgnoringLocalCacheData)
            XCTAssertEqual(config.httpAdditionalHeaders?["Cache-Control"] as? String, "no-store")
        }
        XCTAssertEqual(AnonymousSession.food.configuration.timeoutIntervalForResource, 8)
        XCTAssertEqual(AnonymousSession.media.configuration.timeoutIntervalForResource, 20)
    }

    @MainActor
    func testCurriculumStorageIntegrityAndOfflineReopen() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("Curricula")
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let storage = CurriculumStorage(directory: folder)
        let store = AppStore(now: Date(), isUITest: true, storage: storage)
        let hash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        let name = String(hash.prefix(24)) + ".pdf"
        let json = """
        {"\(name)":{"path":"仅供显示/示例.pdf","sha256":"\(hash)","bytes":3}}
        """
        let manifest = try JSONDecoder().decode(CurriculumManifest.self, from: Data(json.utf8))
        let spec = try CurriculumDownloadSpec(url: "/files/curricula/" + name, manifest: manifest)
        let temporary = root.appendingPathComponent("download")
        let valid = Data("abc".utf8)

        for (input, failure) in [("abd", CurriculumDownloadSpec.Failure.hashMismatch),
                                 ("abcd", .incorrectSize), ("ab", .incorrectSize)] {
            try Data(input.utf8).write(to: temporary)
            do {
                _ = try await storage.install(temporaryFile: temporary, for: spec)
                XCTFail("Tampered content accepted")
            } catch {
                XCTAssertEqual(error as? CurriculumDownloadSpec.Failure, failure)
            }
            XCTAssertFalse(manager.fileExists(atPath: temporary.path))
            XCTAssertTrue(try manager.contentsOfDirectory(atPath: folder.path).isEmpty)
        }

        try valid.write(to: temporary)
        let file = try await storage.install(temporaryFile: temporary, for: spec)
        XCTAssertEqual(file.lastPathComponent, hash + ".pdf")
        XCTAssertEqual(try Data(contentsOf: file), valid)
        XCTAssertEqual(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        let partial = folder.appendingPathComponent(".\(UUID().uuidString).partial")
        try Data("partial".utf8).write(to: partial)
        try Data("bad".utf8).write(to: temporary)
        do {
            _ = try await storage.install(temporaryFile: temporary, for: spec)
            XCTFail("Replaced a verified copy with corrupted content")
        } catch {
            XCTAssertEqual(error as? CurriculumDownloadSpec.Failure, .hashMismatch)
        }
        XCTAssertEqual(try Data(contentsOf: file), valid)
        let reopened = try await store.open(spec, allowDownload: false)
        XCTAssertEqual(reopened, file)
        await store.refreshSaved()
        XCTAssertFalse(manager.fileExists(atPath: partial.path))
        XCTAssertEqual(store.saved.map(\.bytes), [3])
        let report = await store.diagnostics.report()
        XCTAssertTrue(report.contains("verifyCurriculum"))
        XCTAssertFalse(report.contains(hash))
        XCTAssertFalse(report.contains("示例"))
        XCTAssertFalse(report.contains("downloadCurriculum"))

        try Data("bad".utf8).write(to: file)
        do {
            _ = try await store.open(spec, allowDownload: false)
            XCTFail("Reopened a modified file")
        } catch {
            XCTAssertEqual(error as? CurriculumDownloadSpec.Failure, .hashMismatch)
        }
        XCTAssertTrue(store.saved.isEmpty)
        try valid.write(to: temporary)
        _ = try await storage.install(temporaryFile: temporary, for: spec)
        try await storage.remove(spec.id)
        XCTAssertFalse(manager.fileExists(atPath: file.path))
        try valid.write(to: temporary)
        _ = try await storage.install(temporaryFile: temporary, for: spec)
        try await storage.removeAll()
        XCTAssertTrue(try manager.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}
