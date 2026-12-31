import Foundation

public enum CampusID: String, CaseIterable, Codable, Sendable {
    case huangjiahu, qingshan
}

public enum CourseSource: String, Codable, Sendable {
    case manual, imported, schoolSynced
}

public struct LocalCourse: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let name, teacher, location: String
    public let day, startSection, endSection: Int
    public let weeksRaw: String
    public let parsedWeeks: [Int]?
    public let sectionsRaw: String
    public let campus: CampusID
    public let termId, colorToken, note: String
    public let source: CourseSource

    public static let colors = ["blue", "indigo", "teal", "orange", "pink", "purple"]
    public static let teachingWeeks = 1...25
    public static let sections = 1...30

    public var hasValidSections: Bool {
        Self.sections.contains(startSection) && Self.sections.contains(endSection) && startSection <= endSection
    }

    public var needsConfirmation: Bool { parsedWeeks == nil || !hasValidSections }

    /// Files choose their own UUIDs, and school rows derive theirs. Views that merge both
    /// must tell rows apart by origin as well.
    public var rowID: String { "\(source.rawValue).\(id.uuidString)" }

    public enum ValidationError: Error { case invalidCourse }

    /// Preserve unreadable times as raw text. Zero is a sentinel, never a schedulable section.
    public init(id: UUID = UUID(), name: String, teacher: String = "", location: String = "", day: Int,
                startSection: Int, endSection: Int, weeksRaw: String, parsedWeeks: [Int]?,
                sectionsRaw: String = "", campus: CampusID, termId: String, colorToken: String = "blue",
                note: String = "", source: CourseSource = .manual) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ContractValidator.isDay(day), !name.isEmpty,
              !termId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ValidationError.invalidCourse
        }
        self.id = id
        self.name = name
        self.teacher = teacher
        self.location = location
        self.day = day
        self.weeksRaw = weeksRaw
        if let parsedWeeks, !parsedWeeks.isEmpty, parsedWeeks.allSatisfy(Self.teachingWeeks.contains) {
            self.parsedWeeks = Array(Set(parsedWeeks)).sorted()
        } else {
            self.parsedWeeks = nil
        }
        let valid = Self.sections.contains(startSection) && Self.sections.contains(endSection) && startSection <= endSection
        self.startSection = valid ? startSection : 0
        self.endSection = valid ? endSection : 0
        if sectionsRaw.isEmpty && (startSection != 0 || endSection != 0) {
            self.sectionsRaw = "\(startSection)-\(endSection)"
        } else {
            self.sectionsRaw = sectionsRaw
        }
        self.campus = campus
        self.termId = termId
        self.colorToken = Self.colors.contains(colorToken) ? colorToken : "blue"
        self.note = note
        self.source = source
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: fields.decode(UUID.self, forKey: .id),
            name: fields.decode(String.self, forKey: .name),
            teacher: fields.decode(String.self, forKey: .teacher),
            location: fields.decode(String.self, forKey: .location),
            day: fields.decode(Int.self, forKey: .day),
            startSection: fields.decode(Int.self, forKey: .startSection),
            endSection: fields.decode(Int.self, forKey: .endSection),
            weeksRaw: fields.decode(String.self, forKey: .weeksRaw),
            parsedWeeks: fields.decodeIfPresent([Int].self, forKey: .parsedWeeks),
            sectionsRaw: fields.decode(String.self, forKey: .sectionsRaw),
            campus: fields.decode(CampusID.self, forKey: .campus),
            termId: fields.decode(String.self, forKey: .termId),
            colorToken: fields.decode(String.self, forKey: .colorToken),
            note: fields.decode(String.self, forKey: .note),
            source: fields.decode(CourseSource.self, forKey: .source)
        )
    }
}

public struct ScheduleExportBundle: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let exportedAtISO8601, termId: String
    public let campus: CampusID
    public let courses: [LocalCourse]

    public init(schemaVersion: Int = 1, exportedAtISO8601: String, termId: String,
                campus: CampusID, courses: [LocalCourse]) {
        self.schemaVersion = schemaVersion
        self.exportedAtISO8601 = exportedAtISO8601
        self.termId = termId
        self.campus = campus
        self.courses = courses
    }
}

public struct UserTermOverride: Codable, Equatable, Sendable {
    public let termId, week1Monday, updatedAtISO8601: String

    public init(termId: String, week1Monday: String, updatedAtISO8601: String) {
        self.termId = termId
        self.week1Monday = week1Monday
        self.updatedAtISO8601 = updatedAtISO8601
    }
}

public enum GradeAttemptType: String, Codable, CaseIterable, Sendable {
    case regular, retake, makeup
}

/// Keep the original decimal text so incomplete/non-numeric attempts remain editable.
public struct LocalGradeEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let term, code, name, credit, point: String
    public let attemptType: GradeAttemptType
    public let scoreText, note: String
    public let replacementTerm: String?

    public init(id: UUID = UUID(), term: String, code: String, name: String, credit: String,
                point: String, attemptType: GradeAttemptType = .regular, scoreText: String = "", note: String = "",
                replacementTerm: String? = nil) {
        self.id = id
        self.term = term
        self.code = code
        self.name = name
        self.credit = credit
        self.point = point
        self.attemptType = attemptType
        self.scoreText = scoreText
        self.note = note
        self.replacementTerm = replacementTerm
    }
}

public struct PersistedStoreEnvelope<T: Codable & Sendable>: Codable, Sendable {
    public let schemaVersion: Int
    public let updatedAtISO8601: String
    public let payload: T

    public init(schemaVersion: Int = 1, updatedAtISO8601: String, payload: T) {
        self.schemaVersion = schemaVersion
        self.updatedAtISO8601 = updatedAtISO8601
        self.payload = payload
    }
}
