import Foundation
import Observation
import SchoolSession
import WikiContract
import WikiCore

/// A valid answer that would replace something the person can still use. Nothing is saved or
/// shown until they choose it.
struct SchoolProposal: Identifiable, Equatable {
    enum Reason: Equatable { case empty, pendingOnly, differentTerm, tentative }

    let id: UUID
    let scope: SchoolAccountScope
    let terms: [SchoolSyncedTerm]
    let timetable: SchoolSyncedTimetable
    let syncedAt: Date
    let reason: Reason
}

/// What to do with a validated answer. The rule reads only its inputs, so every case is testable.
enum SchoolReplacement: Equatable {
    case commit(select: Bool)
    case hold(SchoolProposal.Reason)

    static func decide(_ new: SchoolSyncedTimetable, explicit: Bool, suggested: Bool, previous: SchoolSyncedTimetable?,
                       displayed: String, displayedHasCourses: Bool) -> Self {
        let guessed = suggested && !explicit
        if let previous, !previous.courses.isEmpty {
            if new.courses.isEmpty { return .hold(.empty) }
            if new.isPendingOnly, !previous.isPendingOnly { return .hold(.pendingOnly) }
            if new.termId != previous.termId { return .hold(guessed ? .tentative : .differentTerm) }
        }
        if new.termId == displayed { return .commit(select: true) }
        // Keep usable local rows in view unless the other semester clearly has something to show.
        if displayedHasCourses, guessed || new.courses.isEmpty || new.isPendingOnly { return .commit(select: false) }
        return .commit(select: !(guessed && new.courses.isEmpty))
    }
}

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
    /// Choices from the latest answer. They never carry dates into the displayed week.
    fileprivate(set) var offered: [SchoolSyncedTerm] = []
    fileprivate(set) var proposal: SchoolProposal?
    /// The last sync could not read the date label, so earlier confirmed dates still apply.
    fileprivate(set) var calendarOutdated = false
    /// The semester the portal did not offer. Empty when it named no active semester at all.
    fileprivate(set) var unavailableTerm: String?
    // One resource never clears or blocks another. A session failure concerns both.
    fileprivate(set) var sessionFailure: SchoolSyncError?
    fileprivate(set) var scheduleFailure: SchoolSyncError?
    fileprivate(set) var gradeFailure: SchoolSyncError?
    /// Changes with every published timetable, so an open sheet can tell that its rows are old.
    fileprivate(set) var scheduleRevision = UUID()
    /// Changes with every grade result and account. Choices made on earlier rows do not carry over.
    fileprivate(set) var gradeRevision = UUID()
    /// The device could not read its own records yet. Try again before asking for a new login.
    fileprivate(set) var restorePending = false
    /// Kept in memory too, in case the locked device could not store the note either.
    fileprivate var revocation: SchoolRevocation?
    fileprivate var operation: UUID?
    fileprivate var clearing = false
    private var loginAttempt = false
    var selectedTerm: String?

    var busy: Bool { operation != nil }
    var failure: SchoolSyncError? { sessionFailure ?? scheduleFailure ?? gradeFailure }
    var failureMessage: String? { sessionMessage ?? scheduleMessage ?? gradeMessage }

    var sessionMessage: String? {
        guard let sessionFailure else { return nil }
        return loginAttempt ? sessionFailure.schoolLoginMessage : sessionFailure.schoolMessage
    }

    var scheduleMessage: String? {
        if let unavailableTerm {
            return unavailableTerm.isEmpty ? "教务系统没有标明当前学期，请选择要同步的学期。"
                : "教务系统未提供 \(termTitle(unavailableTerm))，请改选其他学期。"
        }
        guard let scheduleFailure else { return nil }
        return "教务账号已登录，同步未完成。" + scheduleFailure.schoolMessage + (hasSavedCourses ? "已保留上次的课表。" : "")
    }

    var gradeMessage: String? {
        gradeFailure.map { "教务账号已登录，成绩未更新。" + $0.schoolMessage + (grades == nil ? "" : "已保留上次的成绩。") }
    }

    /// A new login clears this account's saved timetable. Ask first when there is one.
    var hasSavedCourses: Bool { timetable?.courses.isEmpty == false }

    /// Every semester that can be requested, including one only the saved timetable knows.
    var choices: [String] {
        let known = (offered.isEmpty ? terms : offered).map(\.id)
        return known + (timetable.map { known.contains($0.termId) ? [] : [$0.termId] } ?? [])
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

    fileprivate enum Resource { case session, schedule, grades }

    fileprivate func begin(_ resource: Resource, login: Bool = false) -> UUID {
        let token = UUID()
        operation = token
        loginAttempt = login
        switch resource {
        case .session:
            sessionFailure = nil
            scheduleFailure = nil
            gradeFailure = nil
        case .schedule:
            scheduleFailure = nil
            unavailableTerm = nil
            proposal = nil
        case .grades:
            gradeFailure = nil
        }
        return token
    }

    /// Unlike `check`, this ignores cancellation. Once a file is committed, the screen follows it.
    fileprivate func owns(_ token: UUID, scope: SchoolAccountScope) -> Bool {
        operation == token && self.scope == scope
    }

    fileprivate func install(_ timetable: SchoolSyncedTimetable?, terms: [SchoolSyncedTerm], at date: Date?) {
        self.timetable = timetable
        self.terms = terms
        lastSync = date
        scheduleRevision = UUID()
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
        install(nil, terms: [], at: nil)
        offered = []
        proposal = nil
        unavailableTerm = nil
        calendarOutdated = false
        selectedTerm = nil
        dropGrades()
    }

    fileprivate func dropGrades() {
        grades = nil
        gradeSync = nil
        gradeRevision = UUID()
    }
}

private struct OfflineSchoolTransport: HTTPTransport {
    func send(_ request: SchoolHTTPRequest) async throws -> SchoolHTTPResponse {
        throw SchoolSyncError.networkFailure
    }
}

/// Correlates the entries of one refresh. The identifier is random, lives only in memory and is
/// unrelated to the account.
struct SyncAttempt {
    let id: UUID
    let start = Date()
    let trace: SchoolSyncTrace

    init(isUITest: Bool, stage: DiagnosticsEntry.SchoolSync.Stage = .termGet) {
        id = isUITest ? AppStore.testRequestID : UUID()
        trace = SchoolSyncTrace(stage)
    }
}

extension AppStore {
    /// Local only. Safe to repeat after the device is unlocked.
    func restoreSchool() async {
        guard !school.busy, school.state == .signedOut || school.restorePending else { return }
        let attempt = SyncAttempt(isUITest: isUITest, stage: .restore)
        let token = school.begin(.session)
        defer { school.finish(token) }
        do {
            let note = try await persistence.schoolRevocation(keychain: school.keychain)
            if let revocation = note ?? school.revocation {
                try await finishCleanup(revocation, token: token)
                return
            }
            guard school.state == .signedOut else {
                school.restorePending = false
                return
            }
            guard let cache = try await persistence.loadSchool(keychain: school.keychain) else {
                school.restorePending = false
                return
            }
            try school.check(token)
            do {
                try await school.session.restore(cache.scope)
            } catch {
                let state = await school.session.state
                try school.check(token)
                if state == .expired(cache.scope) {
                    // The session is gone, the timetable is not. Keep it readable until the person
                    // logs in again or removes it.
                    school.state = state
                    show(cache)
                    school.restorePending = false
                    if error as? SchoolSyncError == .storageFailure { await noteExpiry(of: cache.scope) }
                }
                throw error
            }
            try school.check(token)
            school.state = .authenticated(cache.scope)
            show(cache)
            school.restorePending = false
            if cache.needsRefresh { school.scheduleFailure = .parseFailure }
            await log(.schoolRestore, cache.needsRefresh ? .failure : .success, attempt: attempt,
                      schoolSync: cache.needsRefresh ? attempt.trace.failure(.parseFailure) : attempt.trace.success(.restore))
        } catch {
            guard school.operation == token else { return }
            let failure = error as? SchoolSyncError ?? .storageFailure
            school.sessionFailure = failure
            // A damaged record stays damaged. A locked one opens later.
            if failure == .storageFailure { school.restorePending = error as? LocalPersistence.Problem != .corrupt }
            await log(.schoolRestore, .failure, attempt: attempt, schoolSync: attempt.trace.failure(failure))
        }
    }

    private func show(_ cache: SchoolCache) {
        school.install(cache.timetable, terms: cache.terms, at: cache.lastSync)
        let selected = cache.isSelected && cache.selectionRevision == local.terms.selectionRevision
        school.selectedTerm = selected ? cache.timetable?.termId : nil
    }

    /// The previous session ended, but its credential could not be erased. Finish that first.
    private func finishCleanup(_ revocation: SchoolRevocation, token: UUID) async throws {
        var failure: SchoolSyncError?
        do { try await school.session.discard(revocation.scope) } catch { failure = .storageFailure }
        if revocation.expired {
            if failure == nil { try await persistence.finishSchoolRevocation() }
            if school.state == .signedOut, let cache = try await persistence.loadSchool(), cache.scope == revocation.scope {
                try school.check(token)
                school.state = .expired(cache.scope)
                show(cache)
            }
        } else {
            try await persistence.clearSchool(keychain: school.keychain, credentialsCleared: failure == nil)
        }
        try school.check(token)
        school.restorePending = failure != nil
        if let failure { throw failure }
        school.revocation = nil
        if revocation.expired { school.sessionFailure = .sessionExpired }
        await log(.schoolRestore)
    }

    private func noteExpiry(of scope: SchoolAccountScope) async {
        school.restorePending = true
        school.revocation = SchoolRevocation(scope: scope, expired: true)
        try? await persistence.revokeSchool(expired: true)
    }

    /// Called when the app returns to the foreground or the device is unlocked.
    func retryLockedStorage() async {
        guard localReady, !isUITest || school.restorePending else { return }
        if local.problems.values.contains(.unavailable) { await loadLocalData() }
        if school.restorePending { await restoreSchool() }
    }

    /// A nil pair opens the school-provided browser flow. Never save either input.
    @discardableResult
    func loginSchool(username: String? = nil, password: String? = nil, preferPasskey: Bool = false) async -> Bool {
        guard !school.busy else { return false }
        if school.state != .signedOut {
            guard await logoutSchool() else { return false }
        }
        // Cancelled while the previous account was being removed. Do not start another one.
        guard !Task.isCancelled else { return false }
        let token = school.begin(.session, login: true)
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
            school.restorePending = false
            await log(.schoolLogin, schoolLogin: await attempt.summary())
            return school.operation == token && school.scope == scope
        } catch {
            guard school.operation == token else { return false }
            school.reset()
            var failure = error as? SchoolSyncError ?? .storageFailure
            var cleared = true
            do { try await school.session.logout() } catch { cleared = false }
            guard school.operation == token else { return false }
            do {
                try await persistence.clearSchool(keychain: school.keychain, credentialsCleared: cleared)
            } catch { cleared = false }
            if !cleared { failure = .storageFailure }
            guard school.operation == token else { return false }
            school.sessionFailure = failure
            await log(.schoolLogin, .failure, schoolLogin: await attempt.summary(failure: failure))
            return false
        }
    }

    /// Refresh one semester. Without `termId` the portal's active semester is requested, which is
    /// what a new login needs. Nothing on screen or on disk changes unless the whole answer is valid.
    func refreshSchoolTimetable(termId requested: String? = nil, campus: Campus) async {
        guard !school.busy, let scope = school.scope else { return }
        let selectionRevision = local.terms.selectionRevision
        let attempt = SyncAttempt(isUITest: isUITest)
        let token = school.begin(.schedule)
        defer { school.finish(token) }
        do {
            let result = try await school.session.fetchSchedule(termId: requested, campus: campus, on: now, scope: scope,
                                                                trace: attempt.trace)
            try school.check(token, scope: scope)
            school.offered = result.terms
            guard let timetable = result.timetable else {
                school.unavailableTerm = requested ?? ""
                school.scheduleFailure = .unsupportedPortalResponse
                await logFailure(.unsupportedPortalResponse, reason: .absentChoice, attempt: attempt)
                return
            }
            let terms = result.terms.map { merged($0, selection: result.selection) }
            let timestamp = isUITest ? now : Date()
            let decision = SchoolReplacement.decide(timetable, explicit: requested != nil,
                                                    suggested: result.selection != .confirmed, previous: school.timetable,
                                                    displayed: termId, displayedHasCourses: !courses.isEmpty)
            if case .hold(let reason) = decision {
                school.proposal = SchoolProposal(id: token, scope: scope, terms: terms, timetable: timetable,
                                                 syncedAt: timestamp, reason: reason)
                // An empty or unreadable grid is more likely a portal problem than a cancelled semester.
                let suspicious = reason == .empty || reason == .pendingOnly
                if suspicious { school.scheduleFailure = .parseFailure }
                attempt.trace.enter(.validate)
                await logFailure(.parseFailure, reason: suspicious ? .emptyProtected : .dataProtected, attempt: attempt,
                                 markers: markers(timetable), outcome: suspicious ? .failure : .pending)
                return
            }
            guard case .commit(let wanted) = decision else { return }
            attempt.trace.enter(.persist)
            let select = wanted && local.terms.selectionRevision == selectionRevision
            try await publish(timetable, terms: terms, at: timestamp, select: select,
                              revision: selectionRevision, scope: scope, token: token)
            school.calendarOutdated = !result.calendarConfirmed && attempt.trace.warning != nil
            await logTerms(attempt)
            await log(.schoolSchedule, attempt: attempt, schoolSync: attempt.trace.success(.persist, markers: markers(timetable)))
        } catch {
            await schoolFailed(error, attempt: attempt, action: .schoolSchedule, token: token, scope: scope)
        }
    }

    /// Dates belong to one semester. Only the same semester may keep an earlier confirmed date,
    /// and only an active semester the portal marked itself is called current.
    private func merged(_ term: SchoolSyncedTerm, selection: SchoolTermSelection) -> SchoolSyncedTerm {
        let known = term.week1Monday == nil ? school.terms.first { $0.id == term.id && $0.week1Monday != nil } : nil
        return SchoolSyncedTerm(id: term.id, isCurrent: term.isCurrent && selection == .confirmed,
                                week1Monday: known?.week1Monday ?? term.week1Monday,
                                endExclusive: known == nil ? term.endExclusive : known?.endExclusive)
    }

    private func publish(_ timetable: SchoolSyncedTimetable, terms: [SchoolSyncedTerm], at timestamp: Date, select: Bool,
                         revision: UUID?, scope: SchoolAccountScope, token: UUID) async throws {
        try await persistence.saveSchoolSchedule(timetable, terms: terms, scope: scope, now: timestamp,
                                                 isSelected: select, selectionRevision: revision)
        guard school.owns(token, scope: scope) else { throw SchoolSyncError.cancelled }
        // A choice made while the file was being written still wins.
        let select = select && local.terms.selectionRevision == revision
        if select, timetable.termId != termId { dismissUndo() }
        school.install(timetable, terms: terms, at: timestamp)
        if select { school.selectedTerm = timetable.termId }
    }

    private func markers(_ timetable: SchoolSyncedTimetable) -> Set<DiagnosticsEntry.SchoolSync.Marker> {
        var markers = Set<DiagnosticsEntry.SchoolSync.Marker>()
        if timetable.courses.isEmpty { markers.insert(.confirmedEmpty) }
        if timetable.isPendingOnly { markers.insert(.pendingOnly) }
        if timetable.termId != termId { markers.insert(.displayTermDiffers) }
        if school.proposal != nil { markers.insert(.previousRetained) }
        return markers
    }

    /// The person accepted the held answer. Replace the saved timetable and show it.
    func acceptSchoolProposal() async {
        guard !school.busy, let proposal = school.proposal, school.scope == proposal.scope else { return }
        let attempt = SyncAttempt(isUITest: isUITest, stage: .persist)
        let token = school.begin(.schedule)
        defer { school.finish(token) }
        do {
            try await publish(proposal.timetable, terms: proposal.terms, at: proposal.syncedAt, select: true,
                              revision: local.terms.selectionRevision, scope: proposal.scope, token: token)
            await log(.schoolSchedule, attempt: attempt,
                      schoolSync: attempt.trace.success(.persist, markers: markers(proposal.timetable)))
        } catch {
            await schoolFailed(error, attempt: attempt, action: .schoolSchedule, token: token, scope: proposal.scope)
            if school.scope == proposal.scope { school.proposal = proposal }
        }
    }

    func declineSchoolProposal() {
        guard !school.busy else { return }
        school.proposal = nil
        school.scheduleFailure = nil
    }

    /// Bring the saved school timetable back into view without asking the portal.
    func showSavedSchoolTerm() async {
        guard !school.busy, let timetable = school.timetable, let date = school.lastSync else { return }
        let scope: SchoolAccountScope
        switch school.state {
        case .authenticated(let current), .expired(let current): scope = current
        default: return
        }
        if timetable.termId != termId { dismissUndo() }
        school.selectedTerm = timetable.termId
        // Losing this only affects which semester opens next time.
        try? await persistence.saveSchoolSchedule(timetable, scope: scope, now: date,
                                                  selectionRevision: local.terms.selectionRevision)
    }

    /// Learn which semesters exist. Displayed courses, dates and the last sync stay as they are.
    func fetchSchoolTerms() async {
        guard !school.busy, let scope = school.scope else { return }
        let attempt = SyncAttempt(isUITest: isUITest)
        let token = school.begin(.schedule)
        defer { school.finish(token) }
        do {
            let terms = try await school.session.fetchTerms(on: now, scope: scope, trace: attempt.trace)
            try school.check(token, scope: scope)
            school.offered = terms
            await logTerms(attempt)
        } catch {
            await schoolFailed(error, attempt: attempt, action: .schoolTerms, token: token, scope: scope)
        }
    }

    func refreshSchoolGrades() async {
        guard !school.busy, let scope = school.scope else { return }
        let attempt = SyncAttempt(isUITest: isUITest, stage: .gradeGet)
        let token = school.begin(.grades)
        defer { school.finish(token) }
        do {
            let grades = try await school.session.fetchGrades(scope: scope, trace: attempt.trace)
            try school.check(token, scope: scope)
            school.grades = grades
            school.gradeSync = isUITest ? now : Date()
            school.gradeRevision = UUID()
            await log(.schoolGrades, attempt: attempt,
                      schoolSync: attempt.trace.success(.gradeTable, markers: grades.entries.isEmpty ? [.confirmedEmpty] : []))
        } catch {
            await schoolFailed(error, attempt: attempt, action: .schoolGrades, token: token, scope: scope)
        }
    }

    private func logTerms(_ attempt: SyncAttempt) async {
        let warning = attempt.trace.warning
        await log(.schoolTerms, warning == nil ? .success : .pending, attempt: attempt,
                  schoolSync: warning ?? attempt.trace.success(.termSelect))
    }

    /// Separate a problem with the semester list from one with the timetable itself.
    private func logFailure(_ failure: SchoolSyncError, reason: DiagnosticsEntry.SchoolSync.Reason? = nil,
                            attempt: SyncAttempt, action: DiagnosticsEntry.Action? = nil,
                            markers: Set<DiagnosticsEntry.SchoolSync.Marker> = [],
                            outcome: DiagnosticsEntry.Outcome = .failure) async {
        var markers = markers
        if action == .schoolGrades ? school.grades != nil : school.timetable != nil { markers.insert(.previousRetained) }
        let detail = attempt.trace.failure(failure, reason: reason, markers: markers)
        let listing: Set<DiagnosticsEntry.SchoolSync.Stage> = [.termGet, .termForm, .termList, .calendarHTTP,
                                                               .calendarParse, .termSelect]
        if action == .schoolGrades {
            await log(.schoolGrades, outcome, attempt: attempt, schoolSync: detail)
        } else if listing.contains(detail.stage) {
            await log(.schoolTerms, outcome, attempt: attempt, schoolSync: detail)
        } else {
            await logTerms(attempt)
            await log(.schoolSchedule, outcome, attempt: attempt, schoolSync: detail)
        }
    }

    private func schoolFailed(_ error: any Error, attempt: SyncAttempt, action: DiagnosticsEntry.Action, token: UUID,
                              scope: SchoolAccountScope) async {
        // The session may already be revoked even if its Keychain deletion failed.
        let state = await school.session.state
        guard school.operation == token, school.scope == scope else { return }
        let failure = error as? SchoolSyncError ?? .storageFailure
        if state == .expired(scope) {
            school.state = .expired(scope)
            school.sessionFailure = failure
            school.proposal = nil
            school.dropGrades()
            if failure == .storageFailure { await noteExpiry(of: scope) }
        } else if action == .schoolGrades {
            school.gradeFailure = failure
        } else {
            school.scheduleFailure = failure
        }
        await logFailure(failure, attempt: attempt, action: action)
    }

    @discardableResult
    func logoutSchool() async -> Bool {
        guard !school.clearing else { return false }
        school.clearing = true
        let token = school.begin(.session)
        let retired: SchoolAccountScope? = switch school.state {
        case .authenticated(let scope), .expired(let scope): scope
        default: nil
        }
        if termId != local.terms.activeTermId { dismissUndo() }
        school.reset()
        defer {
            school.clearing = false
            school.finish(token)
        }
        // The account is already gone from memory. Note the intent, then erase. If the app stops
        // halfway, the next launch continues from the note instead of accepting the old session.
        try? await persistence.revokeSchool(expired: false)
        var success = true
        do { try await school.session.logout() } catch { success = false }
        do {
            try await persistence.clearSchool(keychain: school.keychain, credentialsCleared: success)
        } catch { success = false }
        school.restorePending = !success
        if success {
            school.revocation = nil
        } else {
            if let retired { school.revocation = SchoolRevocation(scope: retired, expired: false) }
            school.sessionFailure = .storageFailure
        }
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
        school.install(SchoolSyncedTimetable(termId: term, courses: rows),
                       terms: [SchoolSyncedTerm(id: term, isCurrent: true, week1Monday: "2026-08-31"),
                               SchoolSyncedTerm(id: "2025-2026-2")], at: now)
        school.selectedTerm = term
        school.grades = SchoolSyncedGrades(entries: AcademicExamples.grades)
        school.gradeSync = now
    }
    #endif
}
