import Foundation
import WikiContract
import WikiCore

/// One active account per actor. Every switch allocates a new cookie jar, scope
/// and generation, including a second login to the same school account.
public actor SchoolSessionActor {
    private struct Snapshot: Codable {
        let scope: SchoolAccountScope
        let cookies: [SchoolCookie]
    }

    private struct Key: Hashable {
        let scope: SchoolAccountScope
        let query: SchoolQuery
    }

    private struct Flight {
        let id = UUID()
        let task: Task<SchoolResult, any Error>
    }

    private let client: SchoolAuthClient
    private let credentials: any CredentialStore
    private var scope: SchoolAccountScope?
    private var generation: UInt64 = 0
    private var canRestore = true
    private var connection: SchoolConnection?
    private var cookies = SchoolCookieJar()
    private var loginTask: Task<SchoolCookieJar, any Error>?
    private var flights: [Key: Flight] = [:]
    private var lastRead: Flight?
    private var pendingRemoval: SchoolAccountScope?
    public private(set) var state: SchoolSessionState = .signedOut

    public init(client: SchoolAuthClient = SchoolAuthClient(),
                credentials: any CredentialStore = InMemoryCredentialStore()) {
        self.client = client
        self.credentials = credentials
    }

    /// Restore is local only. The next explicit sync detects a server-side expiry.
    public func restore(_ saved: SchoolAccountScope) throws {
        guard canRestore, !Task.isCancelled, saved.generation > 0, saved.generation < UInt64.max else {
            throw SchoolSyncError.cancelled
        }
        let data: Data?
        do { data = try credentials.load(for: saved) } catch { throw SchoolSyncError.storageFailure }
        var jar = SchoolCookieJar()
        canRestore = false
        generation = saved.generation
        scope = saved
        guard let data, let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data), snapshot.scope == saved,
              snapshot.cookies.allSatisfy({ $0.retainedName != nil && !$0.value.isEmpty }),
              (try? jar.merge(snapshot.cookies)) != nil, jar.hasSession(for: SchoolEndpoints.probe) else {
            try expire(saved)
            throw SchoolSyncError.sessionExpired
        }
        cookies = jar
        // No transient account binding survives a restart. A restored scope can
        // use its academic session, but cannot silently adopt another identity.
        connection = SchoolConnection(client: client, jar: jar)
        state = .authenticated(saved)
    }

    @discardableResult
    public func login(username: String, password: String, preferPasskey: Bool = false,
                      diagnostics: SchoolLoginDiagnostics? = nil) async throws -> SchoolAccountScope {
        try await start(username: username, password: password, preferPasskey: preferPasskey, diagnostics: diagnostics)
    }

    @discardableResult
    public func loginInteractively(preferPasskey: Bool = false,
                                   diagnostics: SchoolLoginDiagnostics? = nil) async throws -> SchoolAccountScope {
        try await start(username: nil, password: nil, preferPasskey: preferPasskey, diagnostics: diagnostics)
    }

    private func start(username: String?, password: String?, preferPasskey: Bool,
                       diagnostics: SchoolLoginDiagnostics?) async throws -> SchoolAccountScope {
        guard !Task.isCancelled else { throw SchoolSyncError.cancelled }
        try logout()
        guard generation < UInt64.max else { throw SchoolSyncError.storageFailure }
        generation += 1
        let candidate = SchoolAccountScope(generation: generation)
        scope = candidate
        state = .authenticating
        let newConnection = SchoolConnection(client: client, diagnostics: diagnostics)
        let task = Task {
            try await newConnection.login(username: username, password: password, preferPasskey: preferPasskey)
            return await newConnection.jar
        }
        loginTask = task
        do {
            let jar = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            try check(candidate)
            try save(jar, for: candidate)
            connection = newConnection
            loginTask = nil
            state = .authenticated(candidate)
            return candidate
        } catch {
            guard scope == candidate else { throw SchoolSyncError.cancelled }
            try logout()
            throw SchoolSyncError.sanitized(error)
        }
    }

    public func fetchTerms(on date: Date = Date(), scope expected: SchoolAccountScope? = nil) async throws -> [SchoolSyncedTerm] {
        let query = SchoolQuery.terms(day: CampusCalendar.dayString(date))
        return try await fetch(query, expecting: expected) {
            if case .terms(let value) = $0 { return value }
            return nil
        }
    }

    public func fetchTimetable(termId: String, campus: CampusID = .huangjiahu,
                               scope expected: SchoolAccountScope? = nil) async throws -> SchoolSyncedTimetable {
        let query = SchoolQuery.timetable(termId: termId, campus: campus)
        return try await fetch(query, expecting: expected) {
            if case .timetable(let value) = $0 { return value }
            return nil
        }
    }

    public func fetchGrades(termId: String? = nil, scope expected: SchoolAccountScope? = nil) async throws -> SchoolSyncedGrades {
        try await fetch(.grades(termId: termId), expecting: expected) {
            if case .grades(let value) = $0 { return value }
            return nil
        }
    }

    private func fetch<Value: Sendable>(_ query: SchoolQuery, expecting expected: SchoolAccountScope?,
                                        unpack: (SchoolResult) -> Value?) async throws -> Value {
        guard case .authenticated(let current) = state, let connection else { throw SchoolSyncError.sessionExpired }
        if let expected, expected != current { throw SchoolSyncError.cancelled }
        try check(current)
        let key = Key(scope: current, query: query)
        let flight: Flight
        if let existing = flights[key] {
            flight = existing
        } else {
            // Different requests must not interleave cookie rotation or observe an
            // unverified renewal. Identical queries still share one flight.
            let previous = lastRead?.task
            flight = Flight(task: Task {
                if let previous { _ = await previous.result }
                return try await performRead(query, on: connection, scope: current)
            })
            flights[key] = flight
            lastRead = flight
        }
        defer {
            if flights[key]?.id == flight.id { flights[key] = nil }
            if lastRead?.id == flight.id { lastRead = nil }
        }
        do {
            let result = try await withTaskCancellationHandler {
                try await flight.task.value
            } onCancel: {
                flight.task.cancel()
            }
            try check(current)
            guard state == .authenticated(current) else { throw SchoolSyncError.sessionExpired }
            guard let value = unpack(result) else { throw SchoolSyncError.parseFailure }
            return value
        } catch {
            try check(current)
            throw SchoolSyncError.sanitized(error)
        }
    }

    // Finish the scope check and commit before letting a different query use
    // the connection. Duplicate readers share the same result and commit.
    private func performRead(_ query: SchoolQuery, on connection: SchoolConnection,
                             scope current: SchoolAccountScope) async throws -> SchoolResult {
        try check(current)
        guard state == .authenticated(current) else { throw SchoolSyncError.sessionExpired }
        do {
            let result = try await connection.read(query) { renewed in
                try await self.save(renewed, for: current)
            }
            let updatedCookies = await connection.jar
            try check(current)
            if updatedCookies.cookies != cookies.cookies { try save(updatedCookies, for: current) }
            return result
        } catch {
            try check(current)
            let failure = SchoolSyncError.sanitized(error)
            if failure == .sessionExpired, state == .authenticated(current) { try expire(current) }
            throw failure
        }
    }

    private func check(_ expected: SchoolAccountScope) throws {
        guard scope == expected, generation == expected.generation, !Task.isCancelled else { throw SchoolSyncError.cancelled }
    }

    private func save(_ jar: SchoolCookieJar, for scope: SchoolAccountScope) throws {
        let snapshot = Snapshot(scope: scope, cookies: jar.cookies.filter { $0.retainedName != nil })
        guard let data = try? JSONEncoder().encode(snapshot) else { throw SchoolSyncError.storageFailure }
        try check(scope)
        do {
            try credentials.save(data, for: scope)
            cookies = jar
        } catch { throw SchoolSyncError.storageFailure }
    }

    private func revoke() {
        loginTask?.cancel()
        loginTask = nil
        for flight in flights.values { flight.task.cancel() }
        flights.removeAll()
        lastRead = nil
        connection = nil
        cookies = SchoolCookieJar()
    }

    private func clearCredentials() throws {
        guard let pendingRemoval else { return }
        do {
            try credentials.clear(for: pendingRemoval)
            self.pendingRemoval = nil
        } catch { throw SchoolSyncError.storageFailure }
    }

    private func expire(_ current: SchoolAccountScope) throws {
        revoke()
        state = .expired(current)
        pendingRemoval = current
        try clearCredentials()
    }

    /// Invalidate before touching storage. A remote failure never restores local data.
    /// If removal fails (e.g. a locked device), the next logout/login retries it.
    public func logout() throws {
        let retired = cookies
        canRestore = false
        if let scope { pendingRemoval = scope }
        scope = nil
        state = .signedOut
        revoke()
        if !retired.cookies.isEmpty {
            Task { [client] in await client.remoteLogout(cookies: retired) }
        }
        try clearCredentials()
    }
}
