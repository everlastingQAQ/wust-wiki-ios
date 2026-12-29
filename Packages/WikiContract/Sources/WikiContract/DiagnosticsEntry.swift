import Foundation

public struct DiagnosticsEntry: Codable, Sendable {
    public enum Channel: String, Codable, Sendable { case debug, preview, release }
    public enum Action: String, Codable, Sendable {
        case launch, loadTerms, renderSample, openSettings
        case loadBundle, search, downloadCurriculum, verifyCurriculum, fetchFood
        case loadLocalData, saveCourse, importSchedule, undoImport, exportSchedule, saveGrade, updateTermOverride
        case schoolLogin, schoolRestore, schoolTerms, schoolSchedule, schoolGrades, schoolLogout
    }
    public enum Outcome: String, Codable, Sendable, CaseIterable { case success, pending, failure }

    public let timestampISO8601, appVersion, commitShort: String
    public let channel: Channel
    public let osVersion: String
    public let action: Action
    public let outcome: Outcome
    public let durationMs: Int
    public let requestId: UUID

    public init(timestamp: Date, appVersion: String, commitShort: String, channel: Channel,
                osVersion: String, action: Action, outcome: Outcome, durationMs: Int,
                requestId: UUID = UUID()) {
        timestampISO8601 = ISO8601DateFormatter().string(from: timestamp)
        self.appVersion = Self.version(appVersion)
        self.commitShort = commitShort.count == 7 && commitShort.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        } ? commitShort : "unknown"
        self.channel = channel
        self.osVersion = Self.version(osVersion)
        self.action = action
        self.outcome = outcome
        self.durationMs = (0...86_400_000).contains(durationMs) ? durationMs : 0
        self.requestId = requestId
    }

    private static func version(_ raw: String) -> String {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), parts.allSatisfy({ part in
            (1...3).contains(part.count) && part.utf8.allSatisfy { (48...57).contains($0) }
        }) else { return "unknown" }
        return raw
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let timestamp = try fields.decode(String.self, forKey: .timestampISO8601)
        guard let date = ISO8601DateFormatter().date(from: timestamp) else {
            throw DecodingError.dataCorruptedError(forKey: .timestampISO8601, in: fields, debugDescription: "Invalid timestamp")
        }
        try self.init(
            timestamp: date,
            appVersion: fields.decode(String.self, forKey: .appVersion),
            commitShort: fields.decode(String.self, forKey: .commitShort),
            channel: fields.decode(Channel.self, forKey: .channel),
            osVersion: fields.decode(String.self, forKey: .osVersion),
            action: fields.decode(Action.self, forKey: .action),
            outcome: fields.decode(Outcome.self, forKey: .outcome),
            durationMs: fields.decode(Int.self, forKey: .durationMs),
            requestId: fields.decode(UUID.self, forKey: .requestId)
        )
    }
}
