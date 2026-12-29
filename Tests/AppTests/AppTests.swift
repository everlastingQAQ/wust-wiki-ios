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
        XCTAssertTrue(store.courses.isEmpty)
        XCTAssertTrue(store.grades.isEmpty)
        XCTAssertTrue(store.food is MockFoodService)
        let row = try XCTUnwrap(AcademicExamples.courses(termId: store.termId, campus: .huangjiahu).first)
        XCTAssertEqual(TodayAgendaEngine.clockRange(for: row, campusTimes: store.times(.huangjiahu)), "08:20–10:00")
        XCTAssertEqual(TodayAgendaEngine.clockRange(for: row, campusTimes: store.times(.qingshan)), "08:00–09:40")
        await store.logLaunch()
        let entries = await store.diagnostics.entries()
        XCTAssertEqual(entries.map(\.action), [.loadTerms, .loadBundle])
        XCTAssertTrue(entries.allSatisfy { $0.outcome == .success })
        XCTAssertEqual(entries.first?.outcome, .success)
        XCTAssertEqual(entries.first?.channel, store.channel)
        XCTAssertEqual(entries.first?.action, .loadTerms)
    }

    @MainActor
    private func openLocalStore(_ directory: URL) async throws -> AppStore {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-07T09:00:00+08:00"))
        let store = AppStore(now: now, isUITest: true, persistence: LocalPersistence(directory: directory))
        await store.loadLocalData()
        return store
    }

    @MainActor
    func testLocalRoundTripCRUDAndIndependentTermSettings() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try await openLocalStore(folder)
        XCTAssertTrue(store.local.problems.isEmpty)
        let course = try XCTUnwrap(AcademicExamples.courses(termId: store.termId, campus: .huangjiahu).first)
        let grade = try XCTUnwrap(AcademicExamples.grades.first)
        try await store.saveCourse(course)
        try await store.saveGrade(grade)
        let wednesday = try XCTUnwrap(CampusCalendar.date("2026-09-02"))
        try await store.selectTerm("2026-2027-1", week1: wednesday)
        XCTAssertEqual(store.local.terms.overrides.first?.week1Monday, "2026-08-31")
        XCTAssertEqual(store.teachingWeek, .week(2))
        XCTAssertEqual(store.agenda(campus: .huangjiahu).nextOrCurrentLesson?.status, .inProgress(remainingMinutes: 60))
        XCTAssertEqual(store.agenda(campus: .qingshan).nextOrCurrentLesson?.status, .inProgress(remainingMinutes: 40))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)),
                       Set(["courses.json", "grades.json", "term-overrides.json"]))
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        let reopened = try await openLocalStore(folder)
        XCTAssertEqual(reopened.courses, [course])
        XCTAssertEqual(reopened.grades, [grade])
        XCTAssertEqual(reopened.local.terms, store.local.terms)
        try await reopened.selectTerm("2026-2027-2", week1: nil)
        XCTAssertTrue(reopened.courses.isEmpty)
        XCTAssertEqual(reopened.teachingWeek, .unconfirmed(termId: "2026-2027-2"))
        let spring = try await openLocalStore(folder)
        XCTAssertEqual(spring.termId, "2026-2027-2")
        XCTAssertEqual(spring.local.terms.overrides.first?.termId, "2026-2027-1")
        try await spring.selectTerm("2026-2027-1", week1: nil)
        XCTAssertEqual(spring.teachingWeek, .unconfirmed(termId: "2026-2027-1"))
        XCTAssertEqual(spring.courses, [course])
        let edited = try LocalCourse(id: course.id, name: "编辑课程", day: 3, startSection: 5, endSection: 6,
                                     weeksRaw: "3", parsedWeeks: [3], campus: .qingshan, termId: spring.termId)
        try await spring.saveCourse(edited)
        XCTAssertEqual(spring.courses, [edited])
        try await spring.deleteCourse(edited.id)
        try await spring.deleteGrade(grade.id)
        let cleared = try await openLocalStore(folder)
        XCTAssertTrue(cleared.courses.isEmpty)
        XCTAssertTrue(cleared.grades.isEmpty)
        let report = await store.diagnostics.report()
        for action in ["saveCourse", "saveGrade", "updateTermOverride"] { XCTAssertTrue(report.contains(action)) }
        for field in [course.name, course.teacher, course.location, grade.code, grade.term] {
            XCTAssertFalse(report.contains(field))
        }
    }

    @MainActor
    func testCorruptFallbackPreservesBytesAndOtherStores() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let initial = try await openLocalStore(folder)
        try await initial.loadExampleGrades()
        let damaged = folder.appendingPathComponent("courses.json")
        let future = folder.appendingPathComponent("term-overrides.json")
        try Data("{".utf8).write(to: damaged)
        try Data(#"{"schemaVersion":99}"#.utf8).write(to: future)
        let store = try await openLocalStore(folder)
        XCTAssertEqual(store.local.problems[.courses], .corrupt)
        XCTAssertEqual(store.local.problems[.terms], .newerVersion)
        XCTAssertTrue(store.courses.isEmpty)
        XCTAssertEqual(store.grades, initial.grades)
        do {
            try await store.loadExampleSchedule(campus: .huangjiahu)
            XCTFail("Corrupt store was overwritten")
        } catch { XCTAssertEqual(error as? LocalPersistence.Problem, .corrupt) }
        XCTAssertTrue(store.courses.isEmpty)
        XCTAssertEqual(try Data(contentsOf: damaged), Data("{".utf8))
        do {
            try await store.resetCorruptFile(.terms)
            XCTFail("A newer schema cannot be reset as corrupt")
        } catch { XCTAssertEqual(error as? LocalPersistence.Problem, .unavailable) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: future.path))
        try await store.resetCorruptFile(.courses)
        try await store.loadExampleSchedule(campus: .huangjiahu)
        let recovered = try await openLocalStore(folder)
        XCTAssertTrue(recovered.hasExamples)
        XCTAssertEqual(recovered.courses, store.courses)
        try await recovered.removeExampleSchedule()
        XCTAssertTrue(recovered.courses.isEmpty)
    }

    @MainActor
    func testPreviewApplyUndoAndProtectedExport() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try await openLocalStore(folder)
        let first = try XCTUnwrap(AcademicExamples.courses(termId: store.termId, campus: .huangjiahu).first)
        try await store.saveCourse(first)
        let input = """
        {"version":1,"result":{"provider":"wust","lessons":[
          {"name":"示例冲突","day":1,"sections":"1-2","weeks":"2-6周"},
          {"name":"示例待定","day":4,"sections":"3-4","weeks":"另行通知"}]}}
        """
        let preview = try await store.importPreview(Data(input.utf8), campus: .huangjiahu)
        XCTAssertEqual(store.courses, [first])
        XCTAssertEqual(preview.newCount, 2)
        XCTAssertEqual(preview.conflictCount, 1)
        XCTAssertEqual(preview.unconfirmedCount, 1)
        try await store.applyImport(preview)
        XCTAssertEqual(store.courses.count, 3)
        let repeated = try await store.importPreview(Data(input.utf8), campus: .huangjiahu)
        XCTAssertEqual(repeated.duplicateCount, 2)
        let bundle = ScheduleExportBundle(exportedAtISO8601: ISO8601DateFormatter().string(from: store.now),
                                          termId: store.termId, campus: .huangjiahu, courses: store.courses)
        let file = try ScheduleExportFile(bundle)
        let data = try ScheduleFiles.read(file.url)
        XCTAssertEqual(try JSONDecoder().decode(ScheduleExportBundle.self, from: data), bundle)
        XCTAssertEqual(Data(file.text.utf8), data)
        let copied = try await openLocalStore(folder)
        XCTAssertEqual(copied.courses, store.courses)
        try await store.undoImport()
        XCTAssertEqual(store.courses, [first])
        let reopened = try await openLocalStore(folder)
        XCTAssertEqual(reopened.courses, [first])
        let report = await store.diagnostics.report()
        XCTAssertTrue(report.contains("importSchedule"))
        XCTAssertTrue(report.contains("undoImport"))
        XCTAssertFalse(report.contains("示例冲突"))
    }

    @MainActor
    func testGradeStoreDualModeEditAndClear() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try await openLocalStore(folder)
        try await store.loadExampleGrades()
        let summary = store.gradeSummary
        XCTAssertEqual(summary.allAttempts?.count, 4)
        XCTAssertEqual(summary.latestAttempt?.count, 3)
        XCTAssertEqual(summary.allAttempts?.credits, Decimal(string: "14.5"))
        XCTAssertEqual(summary.latestAttempt?.credits, Decimal(string: "10.5"))
        XCTAssertEqual(summary.skipped.count, 1)
        let all = try XCTUnwrap(summary.allAttempts)
        let latest = try XCTUnwrap(summary.latestAttempt)
        XCTAssertEqual(NSDecimalNumber(decimal: all.gpa).doubleValue, 49.7 / 14.5, accuracy: 0.000001)
        XCTAssertEqual(NSDecimalNumber(decimal: latest.gpa).doubleValue, 39.7 / 10.5, accuracy: 0.000001)
        let old = try XCTUnwrap(store.grades.last)
        let edited = LocalGradeEntry(id: old.id, term: old.term, code: old.code, name: old.name, credit: "1", point: "3")
        try await store.saveGrade(edited)
        XCTAssertEqual(store.grades.count, 5)
        XCTAssertTrue(store.gradeSummary.skipped.isEmpty)
        let saved = try await openLocalStore(folder)
        XCTAssertEqual(saved.grades, store.grades)
        try await saved.clearGrades()
        let cleared = try await openLocalStore(folder)
        XCTAssertTrue(cleared.grades.isEmpty)
        XCTAssertNil(cleared.gradeSummary.allAttempts)
    }

    @MainActor
    func testRemovingExamplesAndUndoingAnImportPreserveSubsequentEdits() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try await openLocalStore(folder)
        try await store.loadExampleSchedule(campus: .huangjiahu)
        let savedExample = try XCTUnwrap(store.courses.first)
        let edited = try LocalCourse(id: savedExample.id, name: "保留课程", day: 2, startSection: 6, endSection: 6,
                                     weeksRaw: "3", parsedWeeks: [3], campus: .huangjiahu, termId: store.termId)
        try await store.saveCourse(edited)
        try await store.removeExampleSchedule()
        XCTAssertEqual(store.courses, [edited])
        let input = """
        {"version":1,"result":{"provider":"wust","lessons":[
          {"name":"课程甲","day":1,"sections":"1-2","weeks":"1-6周"},
          {"name":"课程乙","day":4,"sections":"3-4","weeks":"1-6周"}]}}
        """
        let preview = try await store.importPreview(Data(input.utf8), campus: .huangjiahu)
        try await store.applyImport(preview)
        let imported = try XCTUnwrap(preview.courses.first)
        let updated = try LocalCourse(id: imported.id, name: "已编辑", day: 3, startSection: 7, endSection: 8,
                                      weeksRaw: "1", parsedWeeks: [1], campus: .huangjiahu, termId: store.termId)
        try await store.saveCourse(updated)
        try await store.undoImport()
        XCTAssertEqual(store.courses, [edited, updated])
        let reopened = try await openLocalStore(folder)
        XCTAssertEqual(reopened.courses, [edited, updated])
        XCTAssertFalse(reopened.hasExamples)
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
