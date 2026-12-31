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
        case corrupt, newerVersion, unavailable, busy, stalePreview, staleCourse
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
    /// Whether this semester was on screen when it was saved, and under which local selection.
    var isSelected = true
    var selectionRevision: UUID?
    var needsRefresh = false
}

/// Written before any cleanup. While it exists, its session must never be used again.
struct SchoolRevocation: Codable, Sendable, Equatable {
    let scope: SchoolAccountScope
    /// The portal ended the session. The person did not ask for the timetable to be removed.
    let expired: Bool
}

extension LocalPersistence {
    private enum SchoolFile: String, CaseIterable {
        case scope = "school-scope.json"
        case terms = "school-synced-terms.json"
        case timetable = "school-synced-schedule.json"
        case revoked = "school-revoked.json"

        var staged: String { rawValue + ".staged" }
    }

    private struct Scoped<Value: Codable & Sendable>: Codable, Sendable {
        let scope: SchoolAccountScope
        let updatedAt: Date
        let value: Value
        var selectionRevision: UUID?
        var isSelected: Bool?
        /// The timetable file is the commit point. It names the term list it was saved with.
        var generation: UUID?
        /// The list that still counts if the timetable write never happens.
        var committed: [SchoolSyncedTerm]?
        var committedGeneration: UUID?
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
        var cache = SchoolCache(scope: scope)
        var generation: UUID?
        var scheduleReadable = true
        do {
            if let schedule = try schoolFile(.timetable, as: Scoped<SchoolSyncedTimetable>.self) {
                guard schedule.scope == scope, validSchedule(schedule.value) else { throw Problem.corrupt }
                cache.timetable = schedule.value
                cache.lastSync = schedule.updatedAt
                cache.isSelected = schedule.isSelected ?? true
                cache.selectionRevision = schedule.selectionRevision
                generation = schedule.generation
            }
        } catch Problem.corrupt {
            cache.needsRefresh = true
            scheduleReadable = false
        }
        do {
            if let terms = try schoolFile(.terms, as: Scoped<[SchoolSyncedTerm]>.self) {
                guard terms.scope == scope else { throw Problem.corrupt }
                // Without a readable timetable there is no commit to match. Its list is still useful.
                let list = !scheduleReadable || terms.generation == generation ? terms.value
                    : terms.committedGeneration == generation ? terms.committed ?? [] : []
                guard list.isEmpty || validTerms(list) else { throw Problem.corrupt }
                cache.terms = list
            }
        } catch Problem.corrupt { cache.needsRefresh = true }
        schoolScope = scope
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

    /// Commit one generation. The terms file first carries both lists, then the timetable names the
    /// new one. An interruption or a failed write in between leaves the previous pair in force.
    func saveSchoolSchedule(_ timetable: SchoolSyncedTimetable, terms: [SchoolSyncedTerm]? = nil,
                            scope: SchoolAccountScope, now: Date, isSelected: Bool = true,
                            selectionRevision: UUID? = nil) throws {
        guard schoolScope == scope, !Task.isCancelled else { throw SchoolSyncError.cancelled }
        guard validSchedule(timetable), terms.map(validTerms) ?? true else { throw Problem.corrupt }
        // A damaged file may be replaced. One that is only locked right now may still hold the
        // last usable timetable.
        let previous = try readable { try schoolFile(.timetable, as: Scoped<SchoolSyncedTimetable>.self) }
        let known = try readable { try schoolFile(.terms, as: Scoped<[SchoolSyncedTerm]>.self) }
        var generation = previous?.generation
        if let terms {
            let staged = UUID()
            var record = Scoped(scope: scope, updatedAt: now, value: terms)
            record.generation = staged
            if let previous, let known, known.scope == scope {
                record.committed = known.generation == previous.generation ? known.value
                    : known.committedGeneration == previous.generation ? known.committed : nil
                record.committedGeneration = previous.generation
            }
            try writeSchool(record, file: .terms, now: now)
            generation = staged
        }
        var record = Scoped(scope: scope, updatedAt: now, value: timetable, selectionRevision: selectionRevision,
                            isSelected: isSelected)
        record.generation = generation
        try writeSchool(record, file: .timetable, now: now)
    }

    /// Record the end of a session before trying to erase it. A deletion can fail while the device
    /// is locked, and the next launch would otherwise accept the old session again.
    func revokeSchool(expired: Bool) throws {
        guard let scope = try schoolScope ?? readable({ try schoolFile(.scope, as: SchoolAccountScope.self) }) else { return }
        try writeSchool(SchoolRevocation(scope: scope, expired: expired), file: .revoked, now: .now)
    }

    func schoolRevocation(keychain: KeychainCredentialStore? = nil) throws -> SchoolRevocation? {
        try prepareSchoolInstallation(keychain)
        return try schoolFile(.revoked, as: SchoolRevocation.self)
    }

    /// Call only after the matching credential is gone.
    func finishSchoolRevocation() throws { try remove(.revoked) }

    /// Revoke write access first. Try every school file and the service even if
    /// one deletion fails. Never enumerate or delete unrelated local records.
    /// `credentialsCleared` is false while the session's own store still holds an entry.
    func clearSchool(keychain: KeychainCredentialStore? = nil, credentialsCleared: Bool = true) throws {
        pendingSchoolLogin = nil
        schoolScope = nil
        var failed = false
        for file in SchoolFile.allCases where file != .revoked {
            do { try remove(file) } catch { failed = true }
        }
        do { try keychain?.clearAll() } catch { failed = true }
        // Last, and only once nothing is left that a later launch could revive.
        if !failed, credentialsCleared {
            do { try remove(.revoked) } catch { failed = true }
        }
        if failed { throw Problem.unavailable }
    }

    private func remove(_ file: SchoolFile) throws {
        for name in [file.staged, file.rawValue] {
            do {
                try FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile { continue }
        }
    }

    private func validTerms(_ terms: [SchoolSyncedTerm]) -> Bool {
        (1...128).contains(terms.count) && terms.filter(\.isCurrent).count <= 1
            && Set(terms.map(\.id)).count == terms.count && terms.allSatisfy(SchoolParsers.validCalendar)
    }

    private func validSchedule(_ timetable: SchoolSyncedTimetable) -> Bool {
        SchoolParsers.validTerm(timetable.termId) && timetable.courses.count <= 2_000
            && Set(timetable.courses.map(\.id)).count == timetable.courses.count
            && timetable.courses.allSatisfy { $0.source == .schoolSynced && $0.termId == timetable.termId }
    }

    /// Missing is nil. Damaged is `corrupt`. Anything else is a file that exists but cannot be
    /// read at the moment, typically before the first unlock, and is worth another attempt.
    private func schoolFile<Value: Codable & Sendable>(_ file: SchoolFile, as type: Value.Type) throws -> Value? {
        let data: Data
        do {
            data = try Data(contentsOf: directory.appendingPathComponent(file.rawValue))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch { throw Problem.unavailable }
        do { return try LocalStoreCodec.decode(type, from: data) } catch { throw Problem.corrupt }
    }

    private func readable<Value>(_ body: () throws -> Value?) throws -> Value? {
        do { return try body() } catch Problem.corrupt { return nil }
    }

    /// Protect and exclude the staged copy, then move it into place in one step. If anything
    /// fails, the previous file is still there and nothing unprotected was published.
    private func writeSchool<Value: Codable & Sendable>(_ value: Value, file: SchoolFile, now: Date) throws {
        var staged = directory.appendingPathComponent(file.staged)
        do {
            try LocalStoreCodec.write(value, to: staged, updatedAt: now,
                                      options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try staged.setResourceValues(attributes)
            guard rename(staged.path, directory.appendingPathComponent(file.rawValue).path) == 0 else {
                throw Problem.unavailable
            }
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
    }
}
