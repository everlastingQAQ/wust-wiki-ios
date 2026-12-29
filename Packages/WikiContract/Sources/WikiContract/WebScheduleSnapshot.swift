import Foundation

/// Read-only projection. Unknown fields, including any account metadata, are never retained.
/// ScheduleImportEngine applies the stricter file and credential policy before decoding.
public struct WebScheduleSnapshot: Decodable, Sendable {
    public let version: Int
    public let fetchedAt, expiresAt: String?
    public let result: WebScheduleResult

    private enum CodingKeys: String, CodingKey { case version, fetchedAt, expiresAt, result }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        guard let version = fields.integer(.version) else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: fields, debugDescription: "Missing version")
        }
        self.version = version
        fetchedAt = fields.text(.fetchedAt)
        expiresAt = fields.text(.expiresAt)
        result = try fields.decode(WebScheduleResult.self, forKey: .result)
    }
}

public struct WebScheduleResult: Decodable, Sendable {
    public let provider: String
    public let schoolYear, semester: String?
    public let lessons: [WebScheduleLesson]
    public let notes: [String]?

    private enum CodingKeys: String, CodingKey { case provider, schoolYear, semester, lessons, notes }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        provider = try fields.decode(String.self, forKey: .provider)
        schoolYear = fields.text(.schoolYear)
        semester = fields.text(.semester)
        lessons = try fields.decode([WebScheduleLesson].self, forKey: .lessons)
        notes = (try? fields.decode([String].self, forKey: .notes)) ?? fields.text(.notes).map { [$0] }
    }
}

public struct WebScheduleLesson: Decodable, Sendable {
    public let name, teacher, location: String
    public let day: Int
    public let weeksRaw, sectionsRaw: String
    public let startSection, endSection, length: Int?

    private enum CodingKeys: String, CodingKey {
        case name, courseName, teacher, teacherName, location, classroom, room
        case day, weekday, dayOfWeek
        case weeksRaw, weeks, weekText, sectionsRaw, sections, sectionText
        case startSection, endSection, start, end, length
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        guard let name = fields.text(.name) ?? fields.text(.courseName),
              let day = fields.integer(.day) ?? fields.integer(.weekday) ?? fields.integer(.dayOfWeek),
              ContractValidator.isDay(day) else { throw LocalCourse.ValidationError.invalidCourse }
        self.name = name
        self.day = day
        teacher = fields.text(.teacher) ?? fields.text(.teacherName) ?? ""
        location = fields.text(.location) ?? fields.text(.classroom) ?? fields.text(.room) ?? ""
        weeksRaw = fields.text(.weeksRaw) ?? fields.text(.weeks) ?? fields.text(.weekText) ?? ""
        sectionsRaw = fields.text(.sectionsRaw) ?? fields.text(.sections) ?? fields.text(.sectionText) ?? ""
        startSection = fields.integer(.startSection) ?? fields.integer(.start)
        endSection = fields.integer(.endSection) ?? fields.integer(.end)
        length = fields.integer(.length)
    }
}

private extension KeyedDecodingContainer {
    func integer(_ key: Key) -> Int? {
        if let value = try? decode(Int.self, forKey: key) { return value }
        return (try? decode(String.self, forKey: key)).flatMap { Int($0) }
    }

    func text(_ key: Key) -> String? {
        if let value = try? decode(String.self, forKey: key) { return value }
        if let value = try? decode(Int.self, forKey: key) { return String(value) }
        if let array = try? decode([Int].self, forKey: key) { return array.map(String.init).joined(separator: ",") }
        return nil
    }
}
