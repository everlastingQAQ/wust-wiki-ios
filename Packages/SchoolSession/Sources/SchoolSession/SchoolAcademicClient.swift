import Foundation
import WikiContract
import WikiCore

enum SchoolQuery: Hashable, Sendable {
    case terms(day: String)
    case timetable(termId: String, campus: CampusID)
    case grades(termId: String?)
}

enum SchoolResult: Sendable {
    case terms([SchoolSyncedTerm])
    case timetable(SchoolSyncedTimetable)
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
            return .terms(try await terms(day: day))
        case .timetable(let term, let campus):
            return .timetable(try await timetable(termId: term, campus: campus))
        case .grades(let term):
            return .grades(try await grades(termId: term))
        }
    }

    private func academicPage(_ url: URL, form: [String: String]? = nil, referer: URL? = nil) async throws -> String {
        let probing = url == SchoolEndpoints.probe
        guard jar.hasSession(for: url) else {
            if probing { await diagnostics?.record(.noAcademicCookie, in: jar) }
            throw SchoolSyncError.sessionExpired
        }
        let response = try await request(url, form: form, referer: referer)
        guard response.status == 200 else {
            if let raw = response.header("Location"), let location = SchoolEndpoints.redirect(raw, from: url),
               SchoolEndpoints.isLoginPage(location) {
                if probing { await diagnostics?.record(.probeRedirect, in: jar) }
                throw SchoolSyncError.sessionExpired
            }
            if probing { await diagnostics?.record(.probeUnexpected, in: jar) }
            throw SchoolSyncError.unsupportedPortalResponse
        }
        let source = try await checkedAcademicContent(response, probing: probing)
        guard jar.hasSession(for: url) else {
            if probing { await diagnostics?.record(.noAcademicCookie, in: jar) }
            throw SchoolSyncError.sessionExpired
        }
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

    private func terms(day: String) async throws -> [SchoolSyncedTerm] {
        let entry = try await academicPage(SchoolEndpoints.timetable)
        var terms = try SchoolParsers.terms(entry)
        guard let index = terms.firstIndex(where: \.isCurrent), let date = CampusCalendar.date(day) else {
            throw SchoolSyncError.parseFailure
        }
        let calendar = try await academicPage(SchoolEndpoints.calendar, form: ["rq": day])
        // The portal can omit the week label during breaks. Do not infer a start
        // from another semester or prevent a timetable refresh during a holiday.
        if (calendar.contains("li_showWeek") && calendar.contains("第")) || calendar.trimmed.hasPrefix("{") {
            terms[index] = try SchoolParsers.calendar(calendar, termId: terms[index].id, on: date)
        }
        return terms
    }

    private func timetable(termId: String, campus: CampusID) async throws -> SchoolSyncedTimetable {
        guard SchoolParsers.validTerm(termId) else { throw SchoolSyncError.parseFailure }
        let url = SchoolEndpoints.timetable
        let query = try SchoolParsers.timetableForm(try await academicPage(url))
        guard query.options["xnxq01id"]?.contains(termId) == true,
              let template = query.fields["kbjcmsid"], !template.isEmpty else {
            throw SchoolSyncError.unsupportedPortalResponse
        }
        var fields = query.fields
        fields["xnxq01id"] = termId
        fields["zc"] = ""
        let page = try await academicPage(url, form: fields, referer: url)
        if !page.trimmed.hasPrefix("{") {
            let reflected = try SchoolParsers.timetableForm(page)
            guard reflected.fields["xnxq01id"] == termId, reflected.fields["zc"] == "",
                  reflected.fields["kbjcmsid"] == template else { throw SchoolSyncError.unsupportedPortalResponse }
        }
        return try SchoolParsers.timetable(page, termId: termId, campus: campus)
    }

    private func grades(termId: String?) async throws -> SchoolSyncedGrades {
        let entry = SchoolEndpoints.gradeQuery
        let destination = SchoolEndpoints.gradeList
        let page = try await academicPage(entry)
        let form = try PortalForm(document: PortalHTML.parse(page), id: "kscjQueryForm",
                                  page: entry, destination: destination)
        let term = termId ?? ""
        let inputs = form.element.descendants("input").filter { $0["disabled"] == nil }
        guard form.options["kksj"]?.contains(term) == true,
              form.options["kcxz"]?.contains("") == true, form.options["xsfs"]?.contains("all") == true,
              inputs.contains(where: { $0["name"] == "kcmc" }),
              inputs.contains(where: {
                  $0["name"] == "sfxsbcxq" && $0["type"]?.lowercased() == "checkbox" && $0["value"] == "1"
              }) else { throw SchoolSyncError.unsupportedPortalResponse }
        var fields = form.fields
        fields["kksj"] = term
        fields["kcxz"] = ""
        fields["kcmc"] = ""
        fields["xsfs"] = "all"
        fields["sfxsbcxq"] = "1"
        let response = try await academicPage(destination, form: fields, referer: entry)
        return try SchoolParsers.grades(response, termId: termId)
    }
}
