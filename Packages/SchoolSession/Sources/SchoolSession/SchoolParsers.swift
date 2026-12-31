import Foundation
import WikiContract
import WikiCore

public enum SchoolParsers {
    public static func validTerm(_ id: String) -> Bool {
        guard let match = id.wholeMatch(of: /([0-9]{4})-([0-9]{4})-[12]/),
              let first = Int(match.1), let next = Int(match.2) else { return false }
        return first >= 1900 && first + 1 == next
    }

    public static func terms(_ source: String) throws -> [SchoolSyncedTerm] {
        guard source.trimmed.hasPrefix("{") else { return try terms(in: PortalHTML.parse(source)).terms }
        struct TermList: Decodable { let terms: [SchoolSyncedTerm] }
        let terms = try payload(TermList.self, source: source).terms
        guard (1...128).contains(terms.count), Set(terms.map(\.id)).count == terms.count,
              terms.filter(\.isCurrent).count == 1, terms.allSatisfy(validCalendar) else {
            throw SchoolSyncError.parseFailure
        }
        return terms
    }

    struct TermList {
        let terms: [SchoolSyncedTerm]
        /// Only `selected` in the page counts. A browser showing the first option is not a statement
        /// about today's semester.
        let selection: SchoolTermSelection
    }

    /// Reads the choices without judging whether the form could be submitted.
    static func terms(in document: PortalHTML) throws -> TermList {
        let trace = SchoolSyncTrace.current
        guard let form = try? document.one("form", id: "Form1") else {
            trace?.flag(.form, false)
            throw SchoolSyncError.at(.missingForm, .parseFailure)
        }
        trace?.flag(.form, true)
        trace?.enter(.termList)
        let controls = form.controls("xnxq01id")
        guard let select = controls.first, select.tag == "select" else {
            trace?.flag(.term, false)
            throw SchoolSyncError.at(.absentChoice, .parseFailure)
        }
        let items = select.descendants("option").filter { $0["disabled"] == nil }
        let marked = items.filter { $0["selected"] != nil }
        guard controls.count == 1, marked.count <= 1, items.count <= 512 else {
            throw SchoolSyncError.at(.ambiguousSelect)
        }
        let active = (marked.first ?? items.first)?.optionValue.trimmed ?? ""
        // A row the portal no longer uses may carry any identifier. The active one may not.
        let ids = items.map { $0.optionValue.trimmed }.filter(validTerm)
        guard (1...128).contains(ids.count), Set(ids).count == ids.count, active.isEmpty || validTerm(active) || marked.isEmpty else {
            trace?.flag(.term, false)
            throw SchoolSyncError.at(.absentChoice, .parseFailure)
        }
        trace?.flag(.term, true)
        trace?.flag(.explicitSelection, !marked.isEmpty && !active.isEmpty)
        let selection: SchoolTermSelection = !ids.contains(active) ? .none : marked.isEmpty ? .suggested : .confirmed
        return TermList(terms: ids.map { SchoolSyncedTerm(id: $0, isCurrent: $0 == active) }, selection: selection)
    }

    public static func validCalendar(_ term: SchoolSyncedTerm) -> Bool {
        guard validTerm(term.id) else { return false }
        guard let monday = term.week1Monday else { return term.endExclusive == nil }
        guard let start = CampusCalendar.date(monday), CampusCalendar.weekday(start) == 1,
              term.id.split(separator: "-").prefix(2).contains(monday.prefix(4)) else { return false }
        if let rawEnd = term.endExclusive {
            guard let end = CampusCalendar.date(rawEnd),
                  let days = CampusCalendar.calendar.dateComponents([.day], from: start, to: end).day,
                  (1...175).contains(days) else { return false }
        }
        return true
    }

    /// The calendar JSP describes the requested date in Beijing time. It does not
    /// accept a semester identifier. Only the portal's current term receives this anchor.
    public static func calendar(_ source: String, termId: String, on date: Date) throws -> SchoolSyncedTerm {
        guard validTerm(termId) else { throw SchoolSyncError.parseFailure }
        if source.trimmed.hasPrefix("{") {
            let term = try payload(SchoolSyncedTerm.self, source: source)
            guard term.id == termId, term.isCurrent, term.week1Monday != nil, validCalendar(term) else {
                throw SchoolSyncError.parseFailure
            }
            return term
        }
        let document = try PortalHTML.parse(source)
        var labels = document.descendants().filter { $0["id"] == "li_showWeek" }.map(\.text)
        // Read a literal label only, quoted either way and optionally joined from literals.
        // Nothing is evaluated. A variable in the expression leaves the week unknown.
        let setter = #/(?:\$|jQuery)\s*\(\s*(?:"\#li_showWeek"|'\#li_showWeek')\s*\)\s*\.\s*html\s*\(\s*((?:"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*')(?:\s*\+\s*(?:"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'))*)\s*\)/#
        for script in document.descendants("script") where script.raw.utf8.count <= 262_144 {
            for match in script.raw.matches(of: setter).prefix(16) where match.1.utf8.count <= 4096 {
                labels.append(try PortalHTML.parse(literal(match.1)).text)
            }
        }
        let trace = SchoolSyncTrace.current
        trace?.flag(.weekLabel, labels.contains { $0.contains("第") })
        guard labels.contains(where: { $0.contains("第") }) else { throw SchoolSyncError.at(.missingWeek, .parseFailure) }
        let matches = labels.flatMap { $0.matches(of: #/第\s*([0-9]+)\s*周\s*/\s*([0-9]+)\s*周/#) }
        guard let first = matches.first, let week = Int(first.1), let total = Int(first.2),
              (1...25).contains(total), (1...total).contains(week),
              matches.allSatisfy({ Int($0.1) == week && Int($0.2) == total }),
              let start = CampusCalendar.calendar.date(byAdding: .day, value: (1 - week) * 7,
                                                       to: CampusCalendar.monday(containing: date)),
              let end = CampusCalendar.calendar.date(byAdding: .day, value: total * 7, to: start) else {
            throw SchoolSyncError.at(.invalidWeek, .parseFailure)
        }
        let term = SchoolSyncedTerm(id: termId, isCurrent: true, week1Monday: CampusCalendar.dayString(start),
                                    endExclusive: CampusCalendar.dayString(end))
        guard validCalendar(term) else { throw SchoolSyncError.at(.invalidWeek, .parseFailure) }
        return term
    }

    /// Decode the string literals of a setter argument.
    private static func literal(_ source: Substring) -> String {
        var result = ""
        for match in source.matches(of: #/"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)'/#) {
            var rest = match.1 ?? match.2 ?? ""
            while let character = rest.popFirst() {
                guard character == "\\", let escape = rest.popFirst() else { result.append(character); continue }
                switch escape {
                case "n", "r", "t", "b", "f", "v": result.append(" ")
                case "u", "x":
                    let digits = rest.prefix(escape == "u" ? 4 : 2)
                    if let scalar = UInt32(digits, radix: 16).flatMap(UnicodeScalar.init) {
                        result.unicodeScalars.append(scalar)
                        rest = rest.dropFirst(digits.count)
                    }
                default: result.append(escape)
                }
            }
        }
        return result
    }

    /// The full set of controls to submit for one term, all weeks and the page's own template.
    static func timetableRequest(_ document: PortalHTML, termId: String) throws -> (fields: [SchoolFormField], template: String) {
        let page = SchoolEndpoints.timetable
        let trace = SchoolSyncTrace.current
        let form = try PortalForm(document: document, id: "Form1", page: page, destination: page, policy: .repeating)
        trace?.flag(.weekControl, form.fields["zc"] != nil)
        let template = form.fields["kbjcmsid"] ?? ""
        trace?.flag(.template, !template.isEmpty)
        guard form.options["xnxq01id"]?.contains(where: { $0.trimmed == termId }) == true else {
            throw SchoolSyncError.at(.absentChoice)
        }
        guard !template.isEmpty else { throw SchoolSyncError.at(.absentTemplate) }
        return (form.submitting([SchoolFormField(name: "xnxq01id", value: termId),
                                 SchoolFormField(name: "zc", value: "")]), template)
    }

    /// Prove what the returned page describes. The page is never submitted again, so its
    /// unrelated fields, action and tokens do not matter here.
    static func verifyTimetableEcho(_ document: PortalHTML, termId: String, template: String) throws {
        guard let form = try? document.one("form", id: "Form1") else {
            throw SchoolSyncError.at(.missingForm, .parseFailure)
        }
        let trace = SchoolSyncTrace.current
        let values = ["xnxq01id", "zc", "kbjcmsid"].map(form.reflected)
        trace?.flag(.term, values[0] != nil)
        trace?.flag(.weekControl, values[1] != nil)
        trace?.flag(.template, values[2] != nil)
        guard values[0]?.trimmed == termId, values[1] == "", values[2] == template else {
            throw SchoolSyncError.at(.mismatchedEcho)
        }
    }

    static func payload<T: Decodable>(_ type: T.Type, source: String) throws -> T {
        guard source.utf8.count <= 12_000_000 else { throw SchoolSyncError.parseFailure }
        let data = Data(source.utf8)
        let decoder = JSONDecoder()
        if let envelope = try? decoder.decode(Envelope<T>.self, from: data) { return envelope.result }
        guard let value = try? decoder.decode(type, from: data) else { throw SchoolSyncError.parseFailure }
        return value
    }

    private struct Envelope<Value: Decodable>: Decodable { let result: Value }

    // A deterministic namespace for read-only rows. The identifier carries no
    // account, grade, teacher or course text. Repeated parsing yields equal output.
    static func rowID(term: String, index: Int, grade: Bool) -> UUID {
        let number = term.filter(\.isNumber)
        let suffix = String(format: "%012d", index)
        return UUID(uuidString: "\(number.prefix(8))-000\(number.suffix(1))-8000-\(grade ? "b" : "a")000-\(suffix)")!
    }
}
