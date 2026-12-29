import Foundation
import Observation
import WikiCore
import WikiContract

enum Campus: String, CaseIterable, Sendable {
    case huangjiahu, qingshan
    var title: String { self == .huangjiahu ? "黄家湖" : "青山" }
}

@MainActor
@Observable
final class AppStore {
    let diagnostics = DiagnosticsRingBuffer()
    let catalog: CampusCatalog?
    let food: any FoodServiceProtocol
    let storage: CurriculumStorage
    private(set) var saved: [SavedCurriculum] = []
    private(set) var opening: Set<String> = []
    private(set) var storageUnavailable = false
    let terms: TermsDocument?
    let now: Date
    let isUITest: Bool
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    #if DEBUG
    let channel = DiagnosticsEntry.Channel.debug
    #elseif PREVIEW_DIAGNOSTICS
    let channel = DiagnosticsEntry.Channel.preview
    #else
    let channel = DiagnosticsEntry.Channel.release
    #endif

    init(now: Date, isUITest: Bool = false, bundle: Bundle = .main,
         service: (any FoodServiceProtocol)? = nil, storage: CurriculumStorage? = nil) {
        self.now = now
        self.isUITest = isUITest
        if let service {
            food = service
        } else if isUITest {
            food = MockFoodService()
        } else {
            food = LiveFoodService()
        }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        self.storage = storage ?? (isUITest ? CurriculumStorage(directory: temporary) : CurriculumStorage())
        if let url = bundle.url(forResource: "native-index", withExtension: "json", subdirectory: "Data") {
            catalog = try? CampusCatalog(directory: url.deletingLastPathComponent())
        } else {
            catalog = nil
        }
        if let url = bundle.url(forResource: "terms", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            terms = try? JSONDecoder().decode(TermsDocument.self, from: data)
        } else {
            terms = nil
        }
    }

    var teachingWeek: TeachingWeek {
        guard let terms else { return .outOfRange }
        return TeachingWeekCalculator.calculate(now: now, document: terms)
    }

    func sampleCourses(for campus: Campus) -> [LocalCourse] {
        guard let sections = ScheduleParser.parseSections("1-2，2-3"),
              let weeks = ScheduleParser.parseWeeks("1-16周") else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let day = (calendar.component(.weekday, from: now) + 5) % 7 + 1
        let names = ["高等数学", "设计导论"]
        return zip(names, sections).compactMap { name, range in
            guard let first = range.first, let last = range.last else { return nil }
            return try? LocalCourse(name: name, teacher: "示例教师", location: "示例教室 \(first)01",
                day: day, startSection: first, endSection: last, weeks: weeks, campus: campus.rawValue, note: "")
        }
    }

    func period(for course: LocalCourse) -> String? {
        guard let times = catalog?.native.times[course.campus],
              course.startSection > 0, course.startSection <= course.endSection, course.endSection <= times.count,
              let start = times[course.startSection - 1].first,
              let end = times[course.endSection - 1].last,
              ContractValidator.isValidTime(start), ContractValidator.isValidTime(end) else { return nil }
        return "\(start)–\(end)"
    }

    var sampleGPA: Decimal? {
        GPACalculator.calculate([
            .init(code: "X", term: "2026-2027-1", credit: "2", point: "3.5"),
            .init(code: "Y", term: "2026-2027-1", credit: "1", point: "2")
        ], policy: .allAttempts)?.gpa
    }

    func logLaunch() async {
        await log(.loadTerms, terms == nil ? .failure : .success)
        await log(.loadBundle, catalog == nil ? .failure : .success)
        await refreshSaved()
    }

    func log(_ action: DiagnosticsEntry.Action, _ outcome: DiagnosticsEntry.Outcome = .success,
             since start: Date? = nil) async {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let commit = Bundle.main.object(forInfoDictionaryKey: "WikiCommit") as? String ?? ""
        let elapsed = start.map { Int(-$0.timeIntervalSinceNow * 1000) } ?? 0
        let entry = DiagnosticsEntry(timestamp: isUITest ? now : Date(), appVersion: version, commitShort: commit,
            channel: channel, osVersion: "\(os.majorVersion).\(os.minorVersion)",
            action: action, outcome: outcome, durationMs: isUITest ? 0 : elapsed,
            requestId: isUITest ? UUID(uuidString: "00000000-0000-4000-8000-000000000001")! : UUID())
        await diagnostics.append(entry)
    }

    func refreshSaved() async {
        do {
            saved = try await storage.files()
            storageUnavailable = false
        } catch {
            storageUnavailable = true
        }
    }

    func open(_ spec: CurriculumDownloadSpec, allowDownload: Bool) async throws -> URL {
        guard opening.insert(spec.id).inserted else { throw URLError(.resourceUnavailable) }
        defer { opening.remove(spec.id) }
        let start = Date()
        do {
            if let file = try await storage.cachedFile(for: spec) {
                await log(.verifyCurriculum, since: start)
                return file
            }
        } catch {
            await refreshSaved()
            await log(.verifyCurriculum, .failure, since: start)
            throw error
        }
        guard allowDownload, !isUITest else {
            await refreshSaved()
            throw URLError(.fileDoesNotExist)
        }
        let temporary: URL
        do {
            let (file, response) = try await AnonymousSession.curricula.download(from: spec.url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == spec.url else {
                try? FileManager.default.removeItem(at: file)
                throw URLError(.badServerResponse)
            }
            temporary = file
            await log(.downloadCurriculum, since: start)
        } catch {
            await log(.downloadCurriculum, .failure, since: start)
            throw error
        }
        let verification = Date()
        do {
            let destination = try await storage.install(temporaryFile: temporary, for: spec)
            await refreshSaved()
            await log(.verifyCurriculum, since: verification)
            return destination
        } catch {
            await log(.verifyCurriculum, .failure, since: verification)
            throw error
        }
    }
}
