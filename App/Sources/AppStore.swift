import Foundation
import Observation
import SchoolSession
import WikiCore
import WikiContract

typealias Campus = CampusID

extension CampusID {
    var title: String { self == .huangjiahu ? "黄家湖" : "青山" }
}

/// Why the selected semester shows no lesson, and what the visible rows leave out.
struct ScheduleStatus: Equatable {
    enum Absence: Equatable {
        case neverSynced
        /// The school answered and has nothing for this semester.
        case confirmedEmpty
        /// The saved school timetable belongs to another semester.
        case otherTerm(String)
        case unreadable
    }

    let termId: String
    /// Nil whenever at least one course is available.
    let absence: Absence?
    let localUnreadable: Bool
    let pending: [LocalCourse]
    let notes: [String]
    let savedTerm: String?
    let syncedAt: Date?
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
    private(set) var now: Date
    let persistence: LocalPersistence
    let school: SchoolAccount
    private(set) var local: LocalRecords
    private(set) var localReady = false
    private(set) var saving = false
    private(set) var undoImportedIDs: Set<UUID> = []
    @ObservationIgnored private var importBasis: ImportBasis?
    let isUITest: Bool
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    #if DEBUG
    let channel = DiagnosticsEntry.Channel.debug
    #elseif PREVIEW_DIAGNOSTICS
    let channel = DiagnosticsEntry.Channel.preview
    #else
    let channel = DiagnosticsEntry.Channel.release
    #endif

    init(now: Date, isUITest: Bool = false, bundle: Bundle = .main,
         service: (any FoodServiceProtocol)? = nil, storage: CurriculumStorage? = nil,
         persistence: LocalPersistence? = nil, schoolSession: SchoolSessionActor? = nil,
         verification: (any VerificationChallengeHandler)? = nil,
         passkeys: any PasskeyAssertionProvider = BiometricPasskeyProvider()) {
        self.now = now
        self.isUITest = isUITest
        school = SchoolAccount(isUITest: isUITest, session: schoolSession, verification: verification, passkeys: passkeys)
        if let service {
            food = service
        } else if isUITest {
            food = MockFoodService()
        } else {
            food = LiveFoodService()
        }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        self.storage = storage ?? (isUITest ? CurriculumStorage(directory: temporary) : CurriculumStorage())
        let testDirectory = temporary.appendingPathComponent("WUSTWiki", isDirectory: true)
        self.persistence = persistence ?? (isUITest ? LocalPersistence(directory: testDirectory) : LocalPersistence())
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
        local = LocalRecords(terms: TermPreferences(activeTermId: terms?.terms.first?.id ?? "2026-2027-1"))
    }

    func updateClock() {
        guard !isUITest else { return }
        now = Date()
    }

    var termId: String { school.selectedTerm ?? local.terms.activeTermId }
    var termIDs: [String] {
        let choices = (terms?.terms.map(\.id) ?? []) + [termId] + local.courses.rows.map(\.termId)
        return Set(choices + school.terms.map(\.id) + school.choices).sorted()
    }
    var manualCourses: [LocalCourse] { local.courses.rows.filter { $0.termId == termId } }
    var courses: [LocalCourse] {
        manualCourses + schoolCourses
    }
    var grades: [LocalGradeEntry] { local.grades }
    var gradeSummary: GPACalculator.Summary { GPACalculator.summarize(grades) }
    /// A school row can carry the same UUID as an example without being one.
    func isExample(_ course: LocalCourse) -> Bool {
        course.source != .schoolSynced && local.courses.exampleIDs.contains(course.id)
    }
    var hasExamples: Bool { manualCourses.contains(where: isExample) }

    /// The fictional rows to label one by one. While every row is fictional, the notice below the
    /// timetable already says so.
    func labelledExamples(_ rows: [LocalCourse]) -> Set<String> {
        let examples = rows.filter(isExample)
        return examples.count == rows.count ? [] : Set(examples.map(\.rowID))
    }

    /// Whether rows opened earlier are no longer part of the displayed timetable.
    func isObsolete(_ rows: [LocalCourse]) -> Bool {
        let current = courses
        return !rows.allSatisfy(current.contains)
    }

    /// Only problems with the login or the timetable. Grades report theirs on their own page.
    var scheduleNotice: String? {
        if school.restorePending, school.state == .signedOut, !courses.isEmpty {
            return "暂时无法读取已保存的教务数据，请解锁设备后重试。"
        }
        guard school.state != .signedOut else { return nil }
        return school.sessionMessage ?? school.scheduleMessage
    }

    /// One reading of the timetable for 首页 and 课表. It says why there is nothing to show, and
    /// what is left out, instead of calling every empty list “not synced”.
    var scheduleStatus: ScheduleStatus {
        let rows = courses
        let synced = school.timetable
        let unreadable = local.problems[.courses] != nil || local.problems[.terms] != nil
        let absence: ScheduleStatus.Absence? = if !rows.isEmpty {
            nil
        } else if let synced, synced.termId != termId, !synced.courses.isEmpty {
            .otherTerm(synced.termId)
        } else if let synced, synced.termId == termId {
            .confirmedEmpty
        } else if unreadable || school.restorePending {
            .unreadable
        } else {
            .neverSynced
        }
        return ScheduleStatus(termId: termId, absence: absence, localUnreadable: unreadable,
                              pending: rows.filter(\.needsConfirmation),
                              notes: synced?.termId == termId ? synced?.notes ?? [] : [],
                              savedTerm: synced.flatMap { $0.termId != termId && !$0.courses.isEmpty ? $0.termId : nil },
                              syncedAt: synced?.termId == termId ? school.lastSync : nil)
    }
    var teachingWeek: TeachingWeek {
        TeachingWeekCalculator.calculate(now: now, document: terms, termId: termId,
                                         overrides: local.terms.overrides, syncedTerms: school.terms.map(\.definition))
    }

    func times(_ campus: Campus) -> [[String]] { catalog?.native.times[campus.rawValue] ?? [] }

    /// `time` lets a view that follows the system clock ask for the minute it is about to draw.
    func agenda(campus: Campus, at time: Date? = nil) -> TodayAgenda {
        TodayAgendaEngine.agenda(now: time ?? now, document: terms, termId: termId,
                                 overrides: local.terms.overrides, syncedTerms: school.terms.map(\.definition),
                                 courses: courses, campusTimes: times(campus))
    }

    /// “重试读取” covers the local files and the school's saved records alike.
    func retryStorage() async {
        await loadLocalData()
        if school.restorePending { await restoreSchool() }
    }

    func loadLocalData() async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        local = await persistence.load(defaultTerm: terms?.terms.first?.id ?? "2026-2027-1")
        localReady = true
        undoImportedIDs = []
        await log(.loadLocalData, local.problems.isEmpty ? .success : .failure)
    }

    #if DEBUG
    func seedUITestData(schedule: Bool, grades: Bool) {
        guard isUITest else { return }
        if schedule {
            local.courses.rows = AcademicExamples.courses(termId: termId, campus: .huangjiahu)
            local.courses.exampleIDs = Set(courses.map(\.id))
            local.terms.overrides = [UserTermOverride(termId: termId, week1Monday: "2026-08-31",
                                                       updatedAtISO8601: ISO8601DateFormatter().string(from: now))]
        }
        if grades { local.grades = AcademicExamples.grades }
    }
    #endif

    func resetCorruptFile(_ file: LocalPersistence.File) async throws {
        guard !saving else { throw LocalPersistence.Problem.busy }
        saving = true
        defer { saving = false }
        try await persistence.resetCorruptFile(file)
        local.problems.removeValue(forKey: file)
    }

    /// Make changes visible only after a successful write. The gate also prevents reentrant
    /// main-actor calls from publishing an older snapshot over a newer one.
    private func commit(_ file: LocalPersistence.File, _ action: DiagnosticsEntry.Action,
                        _ edit: (inout LocalRecords) -> Void) async throws {
        guard localReady, !saving else { throw LocalPersistence.Problem.busy }
        saving = true
        defer { saving = false }
        var next = local
        edit(&next)
        do {
            try await persistence.save(next, file: file, now: now)
            local = next
            await log(action)
        } catch {
            await log(action, .failure)
            throw error
        }
    }

    /// `original` is the row an editor started from. If it has changed or gone since then, the
    /// edit no longer describes it.
    func saveCourse(_ course: LocalCourse, replacing original: LocalCourse? = nil) async throws {
        guard course.source != .schoolSynced else { throw LocalPersistence.Problem.unavailable }
        if let original {
            guard original.id == course.id, local.courses.rows.contains(original) else {
                throw LocalPersistence.Problem.staleCourse
            }
        }
        try await commit(.courses, .saveCourse) { records in
            if let index = records.courses.rows.firstIndex(where: { $0.id == course.id }) {
                records.courses.rows[index] = course
            } else {
                records.courses.rows.append(course)
            }
            records.courses.exampleIDs.remove(course.id)
        }
        undoImportedIDs.remove(course.id)
    }

    func deleteCourse(_ id: UUID) async throws {
        try await commit(.courses, .saveCourse) { records in
            records.courses.rows.removeAll { $0.id == id }
            records.courses.exampleIDs.remove(id)
        }
        undoImportedIDs.remove(id)
    }

    func loadExampleSchedule(campus: Campus) async throws {
        guard courses.isEmpty else { return }
        let rows = AcademicExamples.courses(termId: termId, campus: campus)
        try await commit(.courses, .saveCourse) { records in
            records.courses.rows.append(contentsOf: rows)
            records.courses.exampleIDs.formUnion(rows.map(\.id))
        }
    }

    func removeExampleSchedule() async throws {
        let ids = Set(manualCourses.map(\.id)).intersection(local.courses.exampleIDs)
        try await commit(.courses, .saveCourse) { records in
            records.courses.rows.removeAll { ids.contains($0.id) }
            records.courses.exampleIDs.subtract(ids)
        }
    }

    func importPreview(_ data: Data, campus: Campus) async throws -> ScheduleImportPreview {
        let term = termId
        let basis = ImportBasis(rows: local.courses.rows, school: schoolCourses)
        let preview = try await Task.detached(priority: .userInitiated) {
            try ScheduleImportEngine.preview(data: data, existing: basis.rows, school: basis.school,
                                             targetTerm: term, campus: campus)
        }.value
        importBasis = basis
        return preview
    }

    /// The rows a preview counted its duplicates and conflicts against.
    private struct ImportBasis: Equatable, Sendable {
        let rows, school: [LocalCourse]
    }

    private var schoolCourses: [LocalCourse] {
        guard let synced = school.timetable, synced.termId == termId else { return [] }
        return synced.courses
    }

    /// A sync, an edit or another semester since the preview makes its counts wrong.
    func isCurrent(_ preview: ScheduleImportPreview) -> Bool {
        preview.targetTerm == termId && importBasis == ImportBasis(rows: local.courses.rows, school: schoolCourses)
    }

    func applyImport(_ preview: ScheduleImportPreview) async throws {
        let ids = Set(preview.courses.map(\.id))
        guard !ids.isEmpty, ids.isDisjoint(with: local.courses.rows.map(\.id)),
              preview.courses.allSatisfy({ $0.source != .schoolSynced }),
              isCurrent(preview) else {
            throw LocalPersistence.Problem.stalePreview
        }
        try await commit(.courses, .importSchedule) { $0.courses.rows.append(contentsOf: preview.courses) }
        undoImportedIDs = ids
    }

    func undoImport() async throws {
        let ids = undoImportedIDs
        guard !ids.isEmpty else { return }
        try await commit(.courses, .undoImport) { records in
            records.courses.rows.removeAll { ids.contains($0.id) }
        }
        undoImportedIDs = []
    }

    func dismissUndo() { undoImportedIDs = [] }

    func saveGrade(_ grade: LocalGradeEntry) async throws {
        try await commit(.grades, .saveGrade) { records in
            if let index = records.grades.firstIndex(where: { $0.id == grade.id }) {
                records.grades[index] = grade
            } else {
                records.grades.append(grade)
            }
        }
    }

    func deleteGrade(_ id: UUID) async throws {
        try await commit(.grades, .saveGrade) { $0.grades.removeAll { $0.id == id } }
    }

    func loadExampleGrades() async throws {
        guard grades.isEmpty else { return }
        try await commit(.grades, .saveGrade) { $0.grades = AcademicExamples.grades }
    }

    func clearGrades() async throws {
        try await commit(.grades, .saveGrade) { $0.grades = [] }
    }

    func selectTerm(_ id: String, week1: Date?) async throws {
        let next = week1.map { date in
            UserTermOverride(termId: id, week1Monday: CampusCalendar.dayString(CampusCalendar.monday(containing: date)),
                             updatedAtISO8601: ISO8601DateFormatter().string(from: now))
        }
        let changed = id != termId
        try await commit(.terms, .updateTermOverride) { records in
            records.terms.activeTermId = id
            records.terms.selectionRevision = UUID()
            records.terms.overrides.removeAll { $0.termId == id }
            if let next { records.terms.overrides.append(next) }
        }
        school.selectedTerm = nil
        if changed { undoImportedIDs = [] }
    }

    func logLaunch() async {
        await log(.loadTerms, terms == nil ? .failure : .success)
        await log(.loadBundle, catalog == nil ? .failure : .success)
        await refreshSaved()
    }

    nonisolated static let testRequestID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!

    func log(_ action: DiagnosticsEntry.Action, _ outcome: DiagnosticsEntry.Outcome = .success,
             since start: Date? = nil, attempt: SyncAttempt? = nil,
             schoolLogin: DiagnosticsEntry.SchoolLogin? = nil, schoolSync: DiagnosticsEntry.SchoolSync? = nil) async {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let commit = Bundle.main.object(forInfoDictionaryKey: "WikiCommit") as? String ?? ""
        let elapsed = (start ?? attempt?.start).map { Int(-$0.timeIntervalSinceNow * 1000) } ?? 0
        let entry = DiagnosticsEntry(timestamp: isUITest ? now : Date(), appVersion: version, commitShort: commit,
            channel: channel, osVersion: "\(os.majorVersion).\(os.minorVersion)",
            action: action, outcome: outcome, durationMs: isUITest ? 0 : elapsed,
            requestId: attempt?.id ?? (isUITest ? Self.testRequestID : UUID()),
            schoolLogin: schoolLogin, schoolSync: schoolSync)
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
