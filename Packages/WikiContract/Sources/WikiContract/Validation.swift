import Foundation

public enum ContractValidator {
    public static func isTime(_ raw: String) -> Bool { isValidTime(raw) }
    public static func isSHA256(_ raw: String) -> Bool { isValidSHA256(raw) }

    public static func isValidTime(_ raw: String) -> Bool {
        let bytes = Array(raw.utf8)
        guard bytes.count == 5, bytes[2] == 58,
              [0, 1, 3, 4].allSatisfy({ (48...57).contains(bytes[$0]) }) else { return false }
        return raw.prefix(2) < "24" && raw.suffix(2) < "60"
    }

    public static func isValidSHA256(_ raw: String) -> Bool {
        raw.utf8.count == 64 && raw.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    public static func isValidCurriculaFilename(_ name: String) -> Bool {
        name.wholeMatch(of: /[a-f0-9]{24}\.(?:pdf|docx?|xlsx?)/) != nil
    }

    public static func isValidStoredFilename(_ name: String) -> Bool {
        name.wholeMatch(of: /[a-f0-9]{64}\.(?:pdf|docx?|xlsx?)/) != nil
    }

    private static let invalidURLCharacters = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)

    /// External links must have a visible host and no embedded credentials.
    public static func safeHTTPSURL(_ raw: String) -> URL? {
        guard raw.utf8.count <= 4096, !raw.contains("\\"),
              !raw.unicodeScalars.contains(where: invalidURLCharacters.contains),
              let parts = URLComponents(string: raw), parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.port == nil || parts.port == 443,
              let host = parts.host, !host.isEmpty, host.utf8.count <= 253,
              parts.percentEncodedHost?.contains("%") == false,
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                  (1...63).contains($0.utf8.count) && !$0.hasPrefix("-") && !$0.hasSuffix("-")
              }),
              host.wholeMatch(of: /[a-zA-Z0-9.-]+/) != nil else { return nil }
        return parts.url
    }

    public static func isDay(_ day: Int) -> Bool { (1...7).contains(day) }
    public static func isPositiveSize(_ bytes: Int64) -> Bool { bytes > 0 }
}

public struct FileDigest: Codable, Sendable {
    public let path, sha256: String
    public let bytes: Int64

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        path = try fields.decode(String.self, forKey: .path)
        sha256 = try fields.decode(String.self, forKey: .sha256)
        bytes = try fields.decode(Int64.self, forKey: .bytes)
        guard !path.isEmpty, ContractValidator.isSHA256(sha256), ContractValidator.isPositiveSize(bytes) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid file digest"))
        }
    }
}

public struct TermsDocument: Codable, Sendable {
    public let schemaVersion: Int
    public let timeZone: String
    public let terms: [TermDefinition]
}

public struct TermDefinition: Codable, Sendable {
    public let id: String
    public let week1Monday, endExclusive: String?
    public let confirmed: Bool
    public let source: String?
}

public struct LocalCourse: Codable, Sendable, Identifiable {
    public let id: UUID
    public let name, teacher, location: String
    public let day, startSection, endSection: Int
    public let weeks: [Int]
    public let campus, note: String

    public init(id: UUID = UUID(), name: String, teacher: String, location: String, day: Int,
                startSection: Int, endSection: Int, weeks: [Int], campus: String, note: String) throws {
        guard ContractValidator.isDay(day), (1...30).contains(startSection),
              (startSection...30).contains(endSection), weeks.allSatisfy({ (1...60).contains($0) }) else {
            throw ValidationError.invalidCourse
        }
        self.id = id
        self.name = name
        self.teacher = teacher
        self.location = location
        self.day = day
        self.startSection = startSection
        self.endSection = endSection
        self.weeks = Array(Set(weeks)).sorted()
        self.campus = campus
        self.note = note
    }

    private enum ValidationError: Error { case invalidCourse }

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
            weeks: fields.decode([Int].self, forKey: .weeks),
            campus: fields.decode(String.self, forKey: .campus),
            note: fields.decode(String.self, forKey: .note)
        )
    }
}
