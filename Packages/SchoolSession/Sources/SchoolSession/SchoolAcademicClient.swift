import Foundation
import WikiContract
import WikiCore

enum SchoolQuery: Hashable, Sendable {
    case terms(day: String)
    case timetable(termId: String, campus: CampusID)
    case schedule(termId: String?, campus: CampusID, day: String)
    case grades(termId: String?)
}

enum SchoolResult: Sendable {
    case terms([SchoolSyncedTerm])
    case timetable(SchoolSyncedTimetable)
    case schedule(SchoolScheduleSync)
    case grades(SchoolSyncedGrades)
}

extension SchoolConnection {
    func probe() async throws {
        let source = try await academicPage(SchoolEndpoints.probe)
        // Blank is the only documented success. Unknown content may be a portal
        // change, so it cannot authorize access or prove that the session expired.
        guard source.trimmed.isEmpty else {
            await diagnostics?.record(.probeUnexpected, in: jar)
            throw SchoolSyncError.unsupportedPortalResponse
        }
    }

    func confirmAccount(_ expected: String) async throws {
        let document = try PortalHTML.parse(try await academicPage(SchoolEndpoints.identity))
        let profile = try document.one("table", id: "xjkpTable")
        let numbers = profile.descendants("td").compactMap { cell -> String? in
            let text = cell.inlineText
            guard let colon = text.firstIndex(where: { $0 == ":" || $0 == "：" }),
                  String(text[..<colon]).trimmed == "学号" else { return nil }
            return String(text[text.index(after: colon)...]).trimmed
        }
        guard numbers.count == 1, let number = numbers.first, !number.isEmpty else {
            throw SchoolSyncError.unsupportedPortalResponse
        }
        guard number == expected else {
            await diagnostics?.record(.identityMismatch, in: jar)
            throw SchoolSyncError.invalidCredentials
        }
    }

    func fetch(_ query: SchoolQuery) async throws -> SchoolResult {
        switch query {
        case .terms(let day):
            return .terms(try await discover(day: day).terms)
        case .timetable(let term, let campus):
            SchoolSyncTrace.current?.enter(.scheduleGet)
            guard SchoolParsers.validTerm(term) else { throw SchoolSyncError.parseFailure }
            let page = try PortalHTML.parse(try await academicPage(SchoolEndpoints.timetable))
            return .timetable(try await timetable(page, termId: term, campus: campus))
        case .schedule(let term, let campus, let day):
            return .schedule(try await schedule(termId: term, campus: campus, day: day))
        case .grades(let term):
            return .grades(try await grades(termId: term))
        }
    }

    private func academicPage(_ url: URL, form: [SchoolFormField]? = nil, referer: URL? = nil) async throws -> String {
        let probing = url == SchoolEndpoints.probe
        guard jar.hasSession(for: url) else {
            if probing { await diagnostics?.record(.noAcademicCookie, in: jar) }
            throw SchoolSyncError.sessionExpired
        }
        let response = try await request(url, fields: form, referer: referer)
        guard response.status == 200 else {
            if let raw = response.header("Location"), let location = SchoolEndpoints.redirect(raw, from: url),
               SchoolEndpoints.isLoginPage(location) {
                if probing { await diagnostics?.record(.probeRedirect, in: jar) }
                throw SchoolSyncError.at(.expired, .sessionExpired)
            }
            if probing { await diagnostics?.record(.probeUnexpected, in: jar) }
            throw SchoolSyncError.at(.redirect)
        }
        let source = try await checkedAcademicContent(response, probing: probing)
        guard jar.hasSession(for: url) else {
            if probing { await diagnostics?.record(.noAcademicCookie, in: jar) }
            throw SchoolSyncError.sessionExpired
        }
        confirmCookies()
        return source
    }

    func checkedAcademicContent(_ response: SchoolHTTPResponse, probing: Bool = false) async throws -> String {
        let source = try response.text()
        let body = source.trimmed
        if !body.isEmpty, !body.hasPrefix("{") {
            let document = try PortalHTML.parse(source)
            if document.isMaintenancePage { throw SchoolSyncError.serviceUnavailable }
            if document.requiresLogin {
                if probing { await diagnostics?.record(document.hasLoginRedirect ? .probeRedirect : .probeRejected, in: jar) }
                throw SchoolSyncError.sessionExpired
            }
        }
        return source
    }

    private struct Discovery {
        let page: PortalHTML
        let terms: [SchoolSyncedTerm]
        let selection: SchoolTermSelection
        let calendarConfirmed: Bool
    }

    /// One fresh page provides the choices, the template and any token for the next submission.
    private func discover(day: String) async throws -> Discovery {
        let trace = SchoolSyncTrace.current
        trace?.enter(.termGet)
        let page = try PortalHTML.parse(try await academicPage(SchoolEndpoints.timetable))
        trace?.enter(.termForm)
        let list = try SchoolParsers.terms(in: page)
        guard let date = CampusCalendar.date(day) else { throw SchoolSyncError.parseFailure }
        let current = list.terms.first(where: \.isCurrent)
        guard let anchor = try await calendar(termId: current?.id, day: day, on: date),
              list.selection == .confirmed else {
            // The label describes a date, not a semester. It cannot confirm a guessed one.
            return Discovery(page: page, terms: list.terms, selection: list.selection, calendarConfirmed: false)
        }
        return Discovery(page: page, terms: list.terms.map { $0.id == anchor.id ? anchor : $0 },
                         selection: list.selection, calendarConfirmed: true)
    }

    /// The date label only adds teaching weeks. A missing or changed label is a warning. Expiry,
    /// throttling, maintenance, cancellation and anything without a trusted response still stop.
    private func calendar(termId: String?, day: String, on date: Date) async throws -> SchoolSyncedTerm? {
        let trace = SchoolSyncTrace.current
        trace?.enter(.calendarHTTP)
        let source: String
        do {
            source = try await academicPage(SchoolEndpoints.calendar, form: [SchoolFormField(name: "rq", value: day)])
        } catch let error as SchoolSyncError where [.unsupportedPortalResponse, .networkFailure, .parseFailure].contains(error) {
            guard let status = lastStatus, status != 503 else { throw error }
            trace?.warn(error)
            return nil
        }
        trace?.enter(.calendarParse)
        guard let termId else { return nil }
        do {
            return try SchoolParsers.calendar(source, termId: termId, on: date)
        } catch let error as SchoolSyncError {
            trace?.warn(error)
            return nil
        }
    }

    private func schedule(termId: String?, campus: CampusID, day: String) async throws -> SchoolScheduleSync {
        let found = try await discover(day: day)
        SchoolSyncTrace.current?.enter(.termSelect)
        let chosen = termId ?? found.terms.first(where: \.isCurrent)?.id
        var timetable: SchoolSyncedTimetable?
        if let chosen, found.terms.contains(where: { $0.id == chosen }) {
            timetable = try await self.timetable(found.page, termId: chosen, campus: campus)
        }
        return SchoolScheduleSync(terms: found.terms, selection: found.selection, timetable: timetable,
                                  calendarConfirmed: found.calendarConfirmed)
    }

    private func timetable(_ page: PortalHTML, termId: String, campus: CampusID) async throws -> SchoolSyncedTimetable {
        let url = SchoolEndpoints.timetable
        let trace = SchoolSyncTrace.current
        trace?.enter(.scheduleTemplate)
        let query = try SchoolParsers.timetableRequest(page, termId: termId)
        trace?.enter(.schedulePost)
        let source = try await academicPage(url, form: query.fields, referer: url)
        trace?.enter(.scheduleEcho)
        if !source.trimmed.hasPrefix("{") {
            try SchoolParsers.verifyTimetableEcho(PortalHTML.parse(source), termId: termId, template: query.template)
        }
        return try SchoolParsers.timetable(source, termId: termId, campus: campus, online: true)
    }

    private func grades(termId: String?) async throws -> SchoolSyncedGrades {
        let entry = SchoolEndpoints.gradeQuery
        let destination = SchoolEndpoints.gradeList
        let trace = SchoolSyncTrace.current
        trace?.enter(.gradeGet)
        let page = try await academicPage(entry)
        trace?.enter(.gradeForm)
        let form = try PortalForm(document: PortalHTML.parse(page), id: "kscjQueryForm",
                                  page: entry, destination: destination)
        let term = termId ?? ""
        let inputs = form.element.descendants("input").filter { $0["disabled"] == nil }
        guard form.options["kksj"]?.contains(term) == true,
              form.options["kcxz"]?.contains("") == true, form.options["xsfs"]?.contains("all") == true,
              inputs.contains(where: { $0["name"] == "kcmc" }),
              inputs.contains(where: {
                  $0["name"] == "sfxsbcxq" && $0["type"]?.lowercased() == "checkbox" && $0["value"] == "1"
              }) else { throw SchoolSyncError.at(.absentChoice) }
        var fields = form.fields
        fields["kksj"] = term
        fields["kcxz"] = ""
        fields["kcmc"] = ""
        fields["xsfs"] = "all"
        fields["sfxsbcxq"] = "1"
        trace?.enter(.gradePost)
        let body = fields.keys.sorted().map { SchoolFormField(name: $0, value: fields[$0] ?? "") }
        let response = try await academicPage(destination, form: body, referer: entry)
        trace?.enter(.gradeTable)
        return try SchoolParsers.grades(response, termId: termId, online: true)
    }
}
