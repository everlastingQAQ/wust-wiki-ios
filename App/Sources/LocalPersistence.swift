import Foundation
import SchoolSession
import WikiContract
import WikiCore

struct CourseCollection: Codable, Sendable, Equatable {
    var rows: [LocalCourse] = []
    // Kept out of exported files. An imported ID can never make a real course a demo.
    var exampleIDs: Set<UUID> = []
}

struct TermPreferences: Codable, Sendable, Equatable {
    var activeTermId: String
    var overrides: [UserTermOverride] = []
    // Changes only when the user saves term settings. No school account data.
    var selectionRevision: UUID?

    func override(for term: String) -> UserTermOverride? {
        overrides.first { $0.termId == term }
    }
}

struct LocalRecords: Sendable {
    var courses = CourseCollection()
    var grades: [LocalGradeEntry] = []
    var terms: TermPreferences
    var problems: [LocalPersistence.File: LocalPersistence.Problem] = [:]
}

/// Isolate all file access, including decoding, from the UI and the M1 curriculum cache.
actor LocalPersistence {
    enum File: String, CaseIterable, Identifiable, Sendable {
        case courses = "courses.json"
        case grades = "grades.json"
        case terms = "term-overrides.json"
        var id: String { rawValue }
    }

    enum Problem: Error, Sendable {
        case corrupt, newerVersion, unavailable, busy, stalePreview
    }

    private let directory: URL
    private var blocked: [File: Problem] = [:]
    private var schoolScope: SchoolAccountScope?
    private var pendingSchoolLogin: UUID?

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("WUSTWiki", isDirectory: true)) {
        self.directory = directory
    }

    private func read<T: Codable & Sendable>(_ file: File, fallback: T, validate: (T) -> Bool) -> T {
        let data: Data
        do {
            data = try Data(contentsOf: directory.appendingPathComponent(file.rawValue))
        } catch CocoaError.fileReadNoSuchFile {
            return fallback
        } catch {
            blocked[file] = .unavailable
            return fallback
        }
        let result = LocalStoreCodec.recover(from: data, fallback: fallback)
        if case .unsupportedVersion = result.failure {
            blocked[file] = .newerVersion
        } else if result.failure != nil || !validate(result.value) {
            blocked[file] = .corrupt
        }
        return blocked[file] == nil ? result.value : fallback
    }

    func load(defaultTerm: String) -> LocalRecords {
        blocked.removeAll()
        let courses = read(.courses, fallback: CourseCollection()) { collection in
            let ids = Set(collection.rows.map(\.id))
            return ids.count == collection.rows.count && collection.exampleIDs.isSubset(of: ids)
                && !collection.rows.contains { $0.source == .schoolSynced }
        }
        let grades = read(.grades, fallback: [LocalGradeEntry]()) { rows in
            Set(rows.map(\.id)).count == rows.count
        }
        let terms = read(.terms, fallback: TermPreferences(activeTermId: defaultTerm)) { preferences in
            !preferences.activeTermId.isEmpty &&
                Set(preferences.overrides.map(\.termId)).count == preferences.overrides.count &&
                preferences.overrides.allSatisfy {
                    guard !$0.termId.isEmpty, let date = CampusCalendar.date($0.week1Monday) else { return false }
                    return CampusCalendar.weekday(date) == 1
                }
        }
        return LocalRecords(courses: courses, grades: grades, terms: terms, problems: blocked)
    }

    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    func save(_ records: LocalRecords, file: File, now: Date) throws {
        if let problem = blocked[file] { throw problem }
        try prepareDirectory()
        let destination = directory.appendingPathComponent(file.rawValue)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        switch file {
        case .courses:
            guard !records.courses.rows.contains(where: { $0.source == .schoolSynced }) else { throw Problem.unavailable }
            try LocalStoreCodec.write(records.courses, to: destination, updatedAt: now, options: options)
        case .grades:
            try LocalStoreCodec.write(records.grades, to: destination, updatedAt: now, options: options)
        case .terms:
            try LocalStoreCodec.write(records.terms, to: destination, updatedAt: now, options: options)
        }
    }

    /// Only explicit, confirmed recovery may discard a damaged file. Never discard a newer schema
    /// or a temporarily inaccessible file (for example, before the device's first unlock).
    func resetCorruptFile(_ file: File) throws {
        guard blocked[file] == .corrupt else { throw Problem.unavailable }
        try FileManager.default.removeItem(at: directory.appendingPathComponent(file.rawValue))
        blocked.removeValue(forKey: file)
    }
}

struct SchoolCache: Sendable {
    let scope: SchoolAccountScope
    var terms: [SchoolSyncedTerm] = []
    var timetable: SchoolSyncedTimetable?
    var lastSync: Date?
    var selectionRevision: UUID?
    var needsRefresh = false
}

extension LocalPersistence {
    private enum SchoolFile: String, CaseIterable {
        case scope = "school-scope.json"
        case terms = "school-synced-terms.json"
        case timetable = "school-synced-schedule.json"
    }

    private struct Scoped<Value: Codable & Sendable>: Codable, Sendable {
        let scope: SchoolAccountScope
        let updatedAt: Date
        let value: Value
        var selectionRevision: UUID?
    }

    private func prepareSchoolInstallation(_ keychain: KeychainCredentialStore?) throws {
        if let keychain {
            try prepareDirectory()
            try SchoolInstallation.prepare(directory: directory) { try clearSchool(keychain: keychain) }
        }
    }

    func prepareSchoolLogin(_ login: UUID, keychain: KeychainCredentialStore?) throws {
        // The first launch may have happened while protected files were locked.
        try prepareSchoolInstallation(keychain)
        try clearSchool(keychain: keychain)
        pendingSchoolLogin = login
    }

    func loadSchool(keychain: KeychainCredentialStore? = nil) throws -> SchoolCache? {
        try prepareSchoolInstallation(keychain)
        guard let scope = try schoolFile(.scope, as: SchoolAccountScope.self) else {
            // Recover if the process ended between the Keychain write and scope commit.
            if keychain != nil { try clearSchool(keychain: keychain) }
            return nil
        }
        guard scope.generation > 0, scope.generation < UInt64.max else { throw Problem.corrupt }
        schoolScope = scope
        var cache = SchoolCache(scope: scope)
        do {
            if let terms = try schoolFile(.terms, as: Scoped<[SchoolSyncedTerm]>.self) {
                guard terms.scope == scope, validTerms(terms.value) else { throw Problem.corrupt }
                cache.terms = terms.value
            }
        } catch { cache.needsRefresh = true }
        do {
            if let schedule = try schoolFile(.timetable, as: Scoped<SchoolSyncedTimetable>.self) {
                guard schedule.scope == scope, validSchedule(schedule.value) else { throw Problem.corrupt }
                cache.timetable = schedule.value
                cache.lastSync = schedule.updatedAt
                cache.selectionRevision = schedule.selectionRevision
            }
        } catch { cache.needsRefresh = true }
        return cache
    }

    func beginSchool(_ scope: SchoolAccountScope, login: UUID, now: Date) throws {
        // A late login completion must not clear a newer account's files.
        guard pendingSchoolLogin == login, schoolScope == nil, !Task.isCancelled else {
            throw SchoolSyncError.cancelled
        }
        pendingSchoolLogin = nil
        try prepareDirectory()
        try writeSchool(scope, file: .scope, now: now)
        schoolScope = scope
    }

    func saveSchoolTerms(_ terms: [SchoolSyncedTerm], scope: SchoolAccountScope, now: Date) throws {
        guard schoolScope == scope, !Task.isCancelled else { throw SchoolSyncError.cancelled }
        guard validTerms(terms) else { throw Problem.corrupt }
        try writeSchool(Scoped(scope: scope, updatedAt: now, value: terms), file: .terms, now: now)
    }

    func saveSchoolSchedule(_ timetable: SchoolSyncedTimetable, scope: SchoolAccountScope, now: Date,
                            selectionRevision: UUID? = nil) throws {
        guard schoolScope == scope, !Task.isCancelled else { throw SchoolSyncError.cancelled }
        guard validSchedule(timetable) else { throw Problem.corrupt }
        let record = Scoped(scope: scope, updatedAt: now, value: timetable, selectionRevision: selectionRevision)
        try writeSchool(record, file: .timetable, now: now)
    }

    /// Revoke write access first. Try every school file and the service even if
    /// one deletion fails. Never enumerate or delete unrelated local records.
    func clearSchool(keychain: KeychainCredentialStore? = nil) throws {
        pendingSchoolLogin = nil
        schoolScope = nil
        var failed = false
        for file in SchoolFile.allCases {
            do {
                try FileManager.default.removeItem(at: directory.appendingPathComponent(file.rawValue))
            } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
                continue
            } catch { failed = true }
        }
        do { try keychain?.clearAll() } catch { failed = true }
        if failed { throw Problem.unavailable }
    }

    private func validTerms(_ terms: [SchoolSyncedTerm]) -> Bool {
        (1...128).contains(terms.count) && terms.filter(\.isCurrent).count == 1
            && Set(terms.map(\.id)).count == terms.count && terms.allSatisfy(SchoolParsers.validCalendar)
    }

    private func validSchedule(_ timetable: SchoolSyncedTimetable) -> Bool {
        SchoolParsers.validTerm(timetable.termId) && timetable.courses.count <= 2_000
            && Set(timetable.courses.map(\.id)).count == timetable.courses.count
            && timetable.courses.allSatisfy { $0.source == .schoolSynced && $0.termId == timetable.termId }
    }

    private func schoolFile<Value: Codable & Sendable>(_ file: SchoolFile, as type: Value.Type) throws -> Value? {
        do {
            let data = try Data(contentsOf: directory.appendingPathComponent(file.rawValue))
            return try LocalStoreCodec.decode(type, from: data)
        } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    private func writeSchool<Value: Codable & Sendable>(_ value: Value, file: SchoolFile, now: Date) throws {
        var url = directory.appendingPathComponent(file.rawValue)
        try LocalStoreCodec.write(value, to: url, updatedAt: now,
                                  options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try url.setResourceValues(attributes)
    }
}
