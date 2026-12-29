import Foundation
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

    func save(_ records: LocalRecords, file: File, now: Date) throws {
        if let problem = blocked[file] { throw problem }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let destination = directory.appendingPathComponent(file.rawValue)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        switch file {
        case .courses:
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
