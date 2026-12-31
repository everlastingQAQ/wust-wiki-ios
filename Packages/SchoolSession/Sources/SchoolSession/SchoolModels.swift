import Foundation
import WikiContract

public enum SchoolPortalKind: String, Codable, Sendable {
    case undergraduate
}

/// The only account identifier retained by the app. Never derived from a student number.
public struct SchoolAccountScope: Hashable, Codable, Sendable {
    public let id: UUID
    public let generation: UInt64
    public let portal: SchoolPortalKind
    public var displayLabel: String { "本科生 · ••••" }

    public init(id: UUID = UUID(), generation: UInt64, portal: SchoolPortalKind = .undergraduate) {
        self.id = id
        self.generation = generation
        self.portal = portal
    }
}

public enum SchoolSessionState: Sendable, Equatable {
    case signedOut
    case authenticating
    case authenticated(SchoolAccountScope)
    case expired(SchoolAccountScope)
}

public struct SchoolSyncedTerm: Codable, Identifiable, Sendable, Equatable {
    public let id: String
    public let isCurrent: Bool
    public let week1Monday: String?
    public let endExclusive: String?

    public init(id: String, isCurrent: Bool = false, week1Monday: String? = nil, endExclusive: String? = nil) {
        self.id = id
        self.isCurrent = isCurrent
        self.week1Monday = week1Monday
        self.endExclusive = endExclusive
    }

    public var definition: TermDefinition {
        TermDefinition(id: id, week1Monday: week1Monday, endExclusive: endExclusive,
                       confirmed: week1Monday != nil, source: "school")
    }
}

/// How the portal identified the active semester.
public enum SchoolTermSelection: String, Sendable { case confirmed, suggested, none }

public struct SchoolSyncedTimetable: Codable, Sendable, Equatable {
    public let termId: String
    public let courses: [LocalCourse]
    /// The portal's own 备注, for arrangements without a weekday or section.
    public let notes: [String]
    public var unconfirmed: [LocalCourse] { courses.filter(\.needsConfirmation) }
    public var isPendingOnly: Bool { !courses.isEmpty && courses.allSatisfy(\.needsConfirmation) }

    public init(termId: String, courses: [LocalCourse], notes: [String] = []) {
        self.termId = termId
        self.courses = courses
        self.notes = notes
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(termId: fields.decode(String.self, forKey: .termId),
                      courses: fields.decode([LocalCourse].self, forKey: .courses),
                      notes: fields.decodeIfPresent([String].self, forKey: .notes) ?? [])
    }
}

/// Everything one refresh learned. Nothing here is current until the caller commits it.
public struct SchoolScheduleSync: Sendable, Equatable {
    public let terms: [SchoolSyncedTerm]
    public let selection: SchoolTermSelection
    /// Missing when the portal does not offer the requested semester, or names none itself.
    public let timetable: SchoolSyncedTimetable?
    /// The date label is optional. Without one, earlier confirmed dates still apply.
    public let calendarConfirmed: Bool
}

/// Deliberately memory-only. No session or grade cache is part of a manual schedule export.
public struct SchoolSyncedGrades: Sendable, Equatable {
    public let entries: [LocalGradeEntry]

    public init(entries: [LocalGradeEntry]) {
        self.entries = entries
    }
}

public enum SchoolSyncError: Error, Equatable, Sendable {
    case invalidCredentials, challengeRequired, challengeCancelled, sessionExpired
    case networkFailure, parseFailure, rateLimited, serviceUnavailable, unsupportedPortalResponse, cancelled
    case storageFailure

    static func sanitized(_ error: any Error) -> Self {
        if error is CancellationError || Task.isCancelled { return .cancelled }
        return error as? Self ?? .networkFailure
    }
}

public enum LoginChallenge: Sendable, Equatable {
    case slider
    case imageCaptcha
    case smsOrSecondFactor
    case interactiveWeb(url: URL)
}

public enum LoginChallengeResponse: Sendable {
    /// Only a genuine CAS service ticket (key "ticket") is accepted as a token.
    case completed(cookies: [SchoolCookie], tokens: [String: String] = [:])
    case cancelled
}

public protocol VerificationChallengeHandler: Sendable {
    func handle(_ challenge: LoginChallenge, at url: URL, cookies: [SchoolCookie]) async throws -> LoginChallengeResponse
}

public struct RequireHumanVerification: VerificationChallengeHandler {
    public init() {}

    public func handle(_ challenge: LoginChallenge, at url: URL,
                       cookies: [SchoolCookie]) async throws -> LoginChallengeResponse {
        throw SchoolSyncError.challengeRequired
    }
}

public enum PasskeyAssertion: Sendable {
    case unavailable
    /// Open the school's own WebAuthn ceremony in the visible browser.
    case interactiveWeb
    /// A custom provider may return only a completed, server-authenticated session.
    case authenticated(cookies: [SchoolCookie])
}

public protocol PasskeyAssertionProvider: Sendable {
    func assertion(for loginURL: URL) async throws -> PasskeyAssertion
}

public struct UnavailablePasskeyProvider: PasskeyAssertionProvider {
    public init() {}
    public func assertion(for loginURL: URL) async throws -> PasskeyAssertion { .unavailable }
}

/// CBC with PKCS#7 padding. The app supplies the OS implementation. No cleartext fallback.
public protocol CASPasswordEncrypting: Sendable {
    func encrypt(_ plaintext: Data, key: Data, iv: Data) throws -> Data
}

/// Synchronous commits run on SchoolSessionActor. This keeps the scope check and the
/// Keychain mutation in a single isolation turn, even when logout races a refresh.
public protocol CredentialStore: Sendable {
    func load(for scope: SchoolAccountScope) throws -> Data?
    func save(_ session: Data, for scope: SchoolAccountScope) throws
    func clear(for scope: SchoolAccountScope) throws
}

public final class InMemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var sessions: [SchoolAccountScope: Data] = [:]

    public init() {}

    public func load(for scope: SchoolAccountScope) -> Data? {
        lock.withLock { sessions[scope] }
    }

    public func save(_ session: Data, for scope: SchoolAccountScope) {
        lock.withLock { sessions[scope] = session }
    }

    public func clear(for scope: SchoolAccountScope) {
        lock.withLock { sessions[scope] = nil }
    }
}
