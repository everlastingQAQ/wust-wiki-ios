import Foundation
import Observation
import SchoolSession
import WikiContract
import WikiCore

@MainActor
@Observable
final class SchoolAccount {
    let session: SchoolSessionActor
    let presenter: InteractiveChallengeHandler
    let keychain: KeychainCredentialStore?
    fileprivate(set) var state: SchoolSessionState = .signedOut
    fileprivate(set) var terms: [SchoolSyncedTerm] = []
    fileprivate(set) var timetable: SchoolSyncedTimetable?
    fileprivate(set) var lastSync: Date?
    fileprivate(set) var grades: SchoolSyncedGrades?
    fileprivate(set) var gradeSync: Date?
    fileprivate(set) var failure: SchoolSyncError?
    fileprivate var operation: UUID?
    fileprivate var clearing = false
    private var loginAttempt = false
    var selectedTerm: String?

    var busy: Bool { operation != nil }
    var failureMessage: String? {
        guard let failure else { return nil }
        if scope != nil { return "教务账号已登录，同步未完成。" + failure.schoolMessage }
        return loginAttempt ? failure.schoolLoginMessage : failure.schoolMessage
    }

    var scope: SchoolAccountScope? {
        if case .authenticated(let scope) = state { return scope }
        return nil
    }

    init(isUITest: Bool, session: SchoolSessionActor?, verification: (any VerificationChallengeHandler)?,
         passkeys: any PasskeyAssertionProvider) {
        let presenter = InteractiveChallengeHandler()
        self.presenter = presenter
        if let session {
            self.session = session
            keychain = nil
        } else if isUITest {
            // Even unintended button taps in a screenshot run cannot open a live login.
            self.session = SchoolSessionActor(client: SchoolAuthClient(transport: OfflineSchoolTransport()))
            keychain = nil
        } else {
            let store = KeychainCredentialStore()
            keychain = store
            let client = SchoolAuthClient(verification: verification ?? presenter, passkeys: passkeys,
                                          encryption: SystemCASPasswordEncryption())
            self.session = SchoolSessionActor(client: client, credentials: store)
        }
    }

    fileprivate func begin(login: Bool = false) -> UUID {
        let token = UUID()
        operation = token
        loginAttempt = login
        failure = nil
        return token
    }

    fileprivate func check(_ token: UUID, scope: SchoolAccountScope? = nil) throws {
        guard !Task.isCancelled, operation == token, scope == nil || self.scope == scope else {
            throw SchoolSyncError.cancelled
        }
    }

    fileprivate func finish(_ token: UUID) {
        if operation == token { operation = nil }
    }

    fileprivate func reset() {
        presenter.cancel()
        state = .signedOut
        terms = []
        selectedTerm = nil
        timetable = nil
        lastSync = nil
        grades = nil
        gradeSync = nil
    }
}

private struct OfflineSchoolTransport: HTTPTransport {
    func send(_ request: SchoolHTTPRequest) async throws -> SchoolHTTPResponse {
        throw SchoolSyncError.networkFailure
    }
}

extension AppStore {
    func restoreSchool() async {
        guard !school.busy, school.state == .signedOut else { return }
        let token = school.begin()
        defer { school.finish(token) }
        do {
            guard let cache = try await persistence.loadSchool(keychain: school.keychain) else { return }
            try school.check(token)
            do {
                try await school.session.restore(cache.scope)
            } catch {
                let state = await school.session.state
                try school.check(token)
                if state == .expired(cache.scope) { school.state = state }
                throw error
            }
            try school.check(token)
            school.state = .authenticated(cache.scope)
            school.terms = cache.terms
            school.timetable = cache.timetable
            school.lastSync = cache.lastSync
            if cache.selectionRevision == local.terms.selectionRevision {
                school.selectedTerm = cache.timetable?.termId
            }
            if cache.needsRefresh { school.failure = .parseFailure }
            await log(.schoolRestore, cache.needsRefresh ? .failure : .success)
        } catch {
            guard school.operation == token else { return }
            school.failure = error as? SchoolSyncError ?? .storageFailure
            await log(.schoolRestore, .failure)
        }
    }

    /// A nil pair opens the school-provided browser flow. Never save either input.
    @discardableResult
    func loginSchool(username: String? = nil, password: String? = nil, preferPasskey: Bool = false) async -> Bool {
        guard !school.busy else { return false }
        if school.state != .signedOut {
            guard await logoutSchool() else { return false }
        }
        let token = school.begin(login: true)
        let attempt = SchoolLoginDiagnostics()
        school.presenter.diagnostics = attempt
        school.state = .authenticating
        defer {
            if school.presenter.diagnostics === attempt { school.presenter.diagnostics = nil }
            school.finish(token)
        }
        do {
            try await persistence.prepareSchoolLogin(token, keychain: school.keychain)
            try school.check(token)
            let scope: SchoolAccountScope
            if let username, let password {
                scope = try await school.session.login(username: username, password: password,
                                                       preferPasskey: preferPasskey, diagnostics: attempt)
            } else {
                scope = try await school.session.loginInteractively(preferPasskey: preferPasskey, diagnostics: attempt)
            }
            try school.check(token)
            try await persistence.beginSchool(scope, login: token, now: now)
            try school.check(token)
            school.state = .authenticated(scope)
            await log(.schoolLogin, schoolLogin: await attempt.summary())
            return school.operation == token && school.scope == scope
        } catch {
            guard school.operation == token else { return false }
            school.reset()
            var failure = error as? SchoolSyncError ?? .storageFailure
            do { try await school.session.logout() } catch { failure = .storageFailure }
            guard school.operation == token else { return false }
            do { try await persistence.clearSchool(keychain: school.keychain) } catch { failure = .storageFailure }
            guard school.operation == token else { return false }
            school.failure = failure
            await log(.schoolLogin, .failure, schoolLogin: await attempt.summary(failure: failure))
            return false
        }
    }

    func refreshSchoolTimetable(termId requested: String? = nil, campus: Campus) async {
        guard !school.busy, let scope = school.scope else { return }
        let selectionRevision = local.terms.selectionRevision
        let token = school.begin()
        defer { school.finish(token) }
        var action = DiagnosticsEntry.Action.schoolTerms
        do {
            let fetched = try await school.session.fetchTerms(on: now, scope: scope)
            try school.check(token, scope: scope)
            let terms = fetched.map { term in
                guard term.week1Monday == nil,
                      let old = school.terms.first(where: { $0.id == term.id && $0.week1Monday != nil }) else { return term }
                return SchoolSyncedTerm(id: term.id, isCurrent: term.isCurrent, week1Monday: old.week1Monday,
                                        endExclusive: old.endExclusive)
            }
            try await persistence.saveSchoolTerms(terms, scope: scope, now: now)
            try school.check(token, scope: scope)
            school.terms = terms
            await log(action)
            try school.check(token, scope: scope)
            action = .schoolSchedule
            guard let term = requested ?? terms.first(where: \.isCurrent)?.id, terms.contains(where: { $0.id == term }) else {
                throw SchoolSyncError.unsupportedPortalResponse
            }
            let timetable = try await school.session.fetchTimetable(termId: term, campus: campus, scope: scope)
            try school.check(token, scope: scope)
            if timetable.courses.isEmpty, let previous = school.timetable,
               previous.termId == term, !previous.courses.isEmpty {
                // A placeholder or incomplete portal response must never erase a usable grid.
                throw SchoolSyncError.parseFailure
            }
            let timestamp = isUITest ? now : Date()
            try await persistence.saveSchoolSchedule(timetable, scope: scope, now: timestamp,
                                                     selectionRevision: selectionRevision)
            try school.check(token, scope: scope)
            school.timetable = timetable
            if local.terms.selectionRevision == selectionRevision {
                if term != termId { dismissUndo() }
                school.selectedTerm = term
            }
            school.lastSync = timestamp
            await log(action)
        } catch {
            await schoolFailed(error, action: action, token: token, scope: scope)
        }
    }

    func refreshSchoolGrades() async {
        guard !school.busy, let scope = school.scope else { return }
        let token = school.begin()
        defer { school.finish(token) }
        do {
            let grades = try await school.session.fetchGrades(scope: scope)
            try school.check(token, scope: scope)
            school.grades = grades
            school.gradeSync = isUITest ? now : Date()
            await log(.schoolGrades)
        } catch {
            await schoolFailed(error, action: .schoolGrades, token: token, scope: scope)
        }
    }

    private func schoolFailed(_ error: any Error, action: DiagnosticsEntry.Action, token: UUID,
                              scope: SchoolAccountScope) async {
        // The session may already be revoked even if its Keychain deletion failed.
        let state = await school.session.state
        guard school.operation == token, school.scope == scope else { return }
        let failure = error as? SchoolSyncError ?? .storageFailure
        school.failure = failure
        if state == .expired(scope) {
            school.state = .expired(scope)
            school.grades = nil
            school.gradeSync = nil
        }
        await log(action, .failure)
    }

    @discardableResult
    func logoutSchool() async -> Bool {
        guard !school.clearing else { return false }
        school.clearing = true
        let token = school.begin()
        if termId != local.terms.activeTermId { dismissUndo() }
        school.reset()
        defer {
            school.clearing = false
            school.finish(token)
        }
        var success = true
        do { try await school.session.logout() } catch { success = false }
        do { try await persistence.clearSchool(keychain: school.keychain) } catch { success = false }
        if !success { school.failure = .storageFailure }
        await log(.schoolLogout, success ? .success : .failure)
        return success
    }

    #if DEBUG
    func seedSchoolSync() {
        guard isUITest else { return }
        let term = local.terms.activeTermId
        let rows = AcademicExamples.courses(termId: term, campus: .huangjiahu).compactMap { item in
            try? LocalCourse(id: item.id, name: item.name, teacher: item.teacher, location: item.location,
                             day: item.day, startSection: item.startSection, endSection: item.endSection,
                             weeksRaw: item.weeksRaw, parsedWeeks: item.parsedWeeks, campus: item.campus,
                             termId: term, colorToken: item.colorToken, source: .schoolSynced)
        }
        school.state = .authenticated(SchoolAccountScope(generation: 1))
        school.terms = [SchoolSyncedTerm(id: term, isCurrent: true, week1Monday: "2026-08-31"),
                        SchoolSyncedTerm(id: "2025-2026-2")]
        school.timetable = SchoolSyncedTimetable(termId: term, courses: rows)
        school.selectedTerm = term
        school.grades = SchoolSyncedGrades(entries: AcademicExamples.grades)
        school.lastSync = now
        school.gradeSync = now
    }
    #endif
}
