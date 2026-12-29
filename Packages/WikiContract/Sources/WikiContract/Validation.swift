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

    public init(schemaVersion: Int = 1, timeZone: String = "Asia/Shanghai", terms: [TermDefinition]) {
        self.schemaVersion = schemaVersion
        self.timeZone = timeZone
        self.terms = terms
    }
}

public struct TermDefinition: Codable, Sendable {
    public let id: String
    public let week1Monday, endExclusive: String?
    public let confirmed: Bool
    public let source: String?

    public init(id: String, week1Monday: String?, endExclusive: String? = nil, confirmed: Bool, source: String? = nil) {
        self.id = id
        self.week1Monday = week1Monday
        self.endExclusive = endExclusive
        self.confirmed = confirmed
        self.source = source
    }
}
