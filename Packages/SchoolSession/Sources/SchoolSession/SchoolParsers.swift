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
        let terms: [SchoolSyncedTerm]
        if source.trimmed.hasPrefix("{") {
            struct TermList: Decodable { let terms: [SchoolSyncedTerm] }
            terms = try payload(TermList.self, source: source).terms
        } else {
            let form = try timetableForm(source)
            guard let choices = form.options["xnxq01id"] else { throw SchoolSyncError.parseFailure }
            terms = choices.filter { !$0.isEmpty }.map {
                SchoolSyncedTerm(id: $0, isCurrent: $0 == form.fields["xnxq01id"])
            }
        }
        guard (1...128).contains(terms.count), Set(terms.map(\.id)).count == terms.count,
              terms.filter(\.isCurrent).count == 1, terms.allSatisfy(validCalendar) else {
            throw SchoolSyncError.parseFailure
        }
        return terms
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
        // Read the literal label only. No JavaScript evaluation.
        let setter = #/(?:\$|jQuery)\(\s*["']#li_showWeek["']\s*\)\s*\.html\(\s*["']([^"']*)["']\s*\)/#
        for script in document.descendants("script") {
            for match in script.raw.matches(of: setter) {
                let fragment = String(match.1).replacingOccurrences(of: #"\/"#, with: "/")
                labels.append(try PortalHTML.parse(fragment).text)
            }
        }
        let matches = labels.flatMap { $0.matches(of: #/第\s*([0-9]+)\s*周\s*/\s*([0-9]+)\s*周/#) }
        guard let first = matches.first, let week = Int(first.1), let total = Int(first.2),
              (1...25).contains(total), (1...total).contains(week),
              matches.allSatisfy({ Int($0.1) == week && Int($0.2) == total }),
              let start = CampusCalendar.calendar.date(byAdding: .day, value: (1 - week) * 7,
                                                       to: CampusCalendar.monday(containing: date)),
              let end = CampusCalendar.calendar.date(byAdding: .day, value: total * 7, to: start) else {
            throw SchoolSyncError.parseFailure
        }
        let term = SchoolSyncedTerm(id: termId, isCurrent: true, week1Monday: CampusCalendar.dayString(start),
                                    endExclusive: CampusCalendar.dayString(end))
        guard validCalendar(term) else { throw SchoolSyncError.parseFailure }
        return term
    }

    static func timetableForm(_ source: String) throws -> PortalForm {
        let page = SchoolEndpoints.timetable
        return try PortalForm(document: PortalHTML.parse(source), id: "Form1", page: page, destination: page)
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
