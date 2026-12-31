import Foundation

/// Finite vocabulary shared by the portal cookie policy and login diagnostics.
public enum SchoolCookieName: String, Codable, Sendable {
    case javaSession = "JSESSIONID", session = "SESSION"
    case academic = "bzb_jsxsd", teaching = "bzb_njw", serverID = "SERVERID"
    case cas = "CAS", tgc = "TGC", casTGC = "CASTGC", sourceTGC = "SOURCEID_TGC", route
}

public struct DiagnosticsEntry: Codable, Sendable {
    public enum Channel: String, Codable, Sendable { case debug, preview, release }
    public enum Action: String, Codable, Sendable {
        case launch, loadTerms, renderSample, openSettings
        case loadBundle, search, downloadCurriculum, verifyCurriculum, fetchFood
        case loadLocalData, saveCourse, importSchedule, undoImport, exportSchedule, saveGrade, updateTermOverride
        case schoolLogin, schoolRestore, schoolTerms, schoolSchedule, schoolGrades, schoolLogout
    }
    public enum Outcome: String, Codable, Sendable, CaseIterable { case success, pending, failure }

    /// No field accepts user, URL, cookie value or server-supplied text.
    public struct SchoolLogin: Codable, Sendable, Equatable {
        public enum Reason: String, Codable, Sendable {
            case browserComplete, noAcademicCookie, probeRedirect, probeRejected, probeUnexpected
            case casExchange, casLogin200, identityMismatch, verified
            case challengeRequired, cancelled, credentialsRejected, expired, unavailable, rateLimited
            case networkFailure, unsupportedResponse, storageFailure
        }

        public let reasons: [Reason]
        public let hostCount: Int
        public let cookieNames: [SchoolCookieName]

        public init(reasons: [Reason], hostCount: Int, cookieNames: Set<SchoolCookieName>) {
            var seen = Set<Reason>()
            self.reasons = reasons.filter { seen.insert($0).inserted }
            self.hostCount = (0...2).contains(hostCount) ? hostCount : 0
            self.cookieNames = cookieNames.sorted { $0.rawValue.lowercased() < $1.rawValue.lowercased() }
        }

        public init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            try self.init(reasons: fields.decode([Reason].self, forKey: .reasons),
                          hostCount: fields.decode(Int.self, forKey: .hostCount),
                          cookieNames: fields.decode(Set<SchoolCookieName>.self, forKey: .cookieNames))
        }
    }

    /// One step of a timetable or grade refresh. Every entry of the same attempt shares `requestId`.
    /// All fields are finite. Nothing the portal sends can be represented here.
    public struct SchoolSync: Codable, Sendable, Equatable {
        public enum Stage: String, Codable, Sendable, CaseIterable {
            case termGet, termForm, termList, calendarHTTP, calendarParse, termSelect
            case scheduleGet, scheduleTemplate, schedulePost, scheduleEcho, scheduleGrid
            case gradeGet, gradeForm, gradePost, gradeTable, validate, persist, restore
        }
        public enum Reason: String, Codable, Sendable, CaseIterable {
            case status, redirect, trust, network, rateLimited, maintenance, expired, cancelled
            case missingForm, methodOrAction, repeatedHidden, ambiguousSelect, absentChoice, absentTemplate
            case mismatchedEcho, unverifiedSource, missingWeek, invalidWeek, gridShape, unreadable
            case dataProtected, emptyProtected, superseded, storage
        }
        public enum Flag: String, Codable, Sendable, CaseIterable, Comparable {
            case form, term, explicitSelection, template, weekControl, weekLabel, grid, gradeTable
            public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
        }
        public enum Presence: String, Codable, Sendable { case present, absent, notChecked }
        public enum Marker: String, Codable, Sendable, CaseIterable {
            case previousRetained, confirmedEmpty, pendingOnly, displayTermDiffers, sessionExpired
        }

        public let stage: Stage
        public let reason: Reason?
        public let httpStatus: Int?
        public let markers: [Marker]
        private let present, absent: [Flag]

        public init(stage: Stage, reason: Reason? = nil, httpStatus: Int? = nil,
                    flags: [Flag: Bool] = [:], markers: Set<Marker> = []) {
            self.stage = stage
            self.reason = reason
            self.httpStatus = httpStatus.flatMap { (100...599).contains($0) ? $0 : nil }
            self.markers = Marker.allCases.filter(markers.contains)
            present = flags.filter(\.value).keys.sorted()
            absent = flags.filter { !$0.value }.keys.sorted()
        }

        public func presence(_ flag: Flag) -> Presence {
            present.contains(flag) ? .present : absent.contains(flag) ? .absent : .notChecked
        }

        public init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            var flags: [Flag: Bool] = [:]
            for flag in try fields.decode([Flag].self, forKey: .present) { flags[flag] = true }
            for flag in try fields.decode([Flag].self, forKey: .absent) { flags[flag] = false }
            try self.init(stage: fields.decode(Stage.self, forKey: .stage),
                          reason: fields.decodeIfPresent(Reason.self, forKey: .reason),
                          httpStatus: fields.decodeIfPresent(Int.self, forKey: .httpStatus), flags: flags,
                          markers: fields.decode(Set<Marker>.self, forKey: .markers))
        }
    }

    public let timestampISO8601, appVersion, commitShort: String
    public let channel: Channel
    public let osVersion: String
    public let action: Action
    public let outcome: Outcome
    public let durationMs: Int
    public let requestId: UUID
    public let schoolLogin: SchoolLogin?
    public let schoolSync: SchoolSync?

    public init(timestamp: Date, appVersion: String, commitShort: String, channel: Channel,
                osVersion: String, action: Action, outcome: Outcome, durationMs: Int,
                requestId: UUID = UUID(), schoolLogin: SchoolLogin? = nil,
                schoolSync: SchoolSync? = nil) {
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
        self.schoolLogin = action == .schoolLogin ? schoolLogin : nil
        self.schoolSync = switch action {
        case .schoolTerms, .schoolSchedule, .schoolGrades, .schoolRestore: schoolSync
        default: nil
        }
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
            requestId: fields.decode(UUID.self, forKey: .requestId),
            schoolLogin: fields.decodeIfPresent(SchoolLogin.self, forKey: .schoolLogin),
            schoolSync: fields.decodeIfPresent(SchoolSync.self, forKey: .schoolSync)
        )
    }
}
