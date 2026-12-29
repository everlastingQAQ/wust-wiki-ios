import Foundation
import WikiContract

public enum TeachingWeek: Equatable, Sendable {
    case beforeTerm
    case week(Int)
    case outOfRange
    case unconfirmed(termId: String)

    public var number: Int? {
        if case .week(let value) = self { return value }
        return nil
    }
}

public enum CampusCalendar {
    public static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        calendar.firstWeekday = 2
        return calendar
    }()

    public static func weekday(_ date: Date) -> Int {
        (calendar.component(.weekday, from: date) + 5) % 7 + 1
    }

    public static func monday(containing date: Date) -> Date {
        calendar.date(byAdding: .day, value: 1 - weekday(date), to: calendar.startOfDay(for: date))!
    }

    public static func dayString(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    public static func date(_ raw: String?) -> Date? {
        guard let raw, raw.wholeMatch(of: /[0-9]{4}-[0-9]{2}-[0-9]{2}/) != nil else { return nil }
        let parts = raw.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, parts[0] > 0,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              dayString(date) == raw else { return nil }
        return date
    }
}

public enum TeachingWeekCalculator {
    /// An explicitly selected term never borrows an adjacent term's calendar.
    public static func calculate(now: Date, document: TermsDocument?, termId: String,
                                 overrides: [UserTermOverride] = [], syncedTerms: [TermDefinition] = []) -> TeachingWeek {
        let validDocument = document?.schemaVersion == 1 && document?.timeZone == "Asia/Shanghai"
        var terms = validDocument ? (document?.terms ?? []) : []
        // A selector entry alone is not a calendar. Prefer a confirmed school date
        // over the bundle, while retaining a valid baseline for other semesters.
        for synced in syncedTerms where !overrides.contains(where: { $0.termId == synced.id }) {
            if synced.confirmed, let start = CampusCalendar.date(synced.week1Monday),
               CampusCalendar.weekday(start) == 1 {
                terms.removeAll { $0.id == synced.id }
                terms.append(synced)
            } else if !terms.contains(where: { $0.id == synced.id }) {
                terms.append(TermDefinition(id: synced.id, week1Monday: nil, confirmed: false))
            }
        }
        let term = terms.first { $0.id == termId }
        let start: Date
        if let override = overrides.first(where: { $0.termId == termId }) {
            guard let monday = CampusCalendar.date(override.week1Monday) else { return .outOfRange }
            start = monday
        } else {
            guard let term else { return .unconfirmed(termId: termId) }
            guard term.confirmed else { return .unconfirmed(termId: termId) }
            guard let monday = CampusCalendar.date(term.week1Monday) else { return .outOfRange }
            start = monday
        }

        let calendar = CampusCalendar.calendar
        guard CampusCalendar.weekday(start) == 1 else { return .outOfRange }
        let today = calendar.startOfDay(for: now)
        if today < start { return .beforeTerm }
        if let rawEnd = term?.endExclusive {
            guard let end = CampusCalendar.date(rawEnd), today < end else { return .outOfRange }
        }
        // The next term's user-confirmed Monday also supersedes its bundled date. A short
        // autumn term must not continue into spring just because it lacks an explicit end.
        let otherStarts = overrides.filter { $0.termId != termId }.map(\.week1Monday)
        let baselineStarts = terms.compactMap { next -> String? in
            guard next.id != termId, next.confirmed,
                  !overrides.contains(where: { $0.termId == next.id }) else { return nil }
            return next.week1Monday
        }
        for raw in otherStarts + baselineStarts {
            if let nextStart = CampusCalendar.date(raw), nextStart > start, today >= nextStart {
                return .outOfRange
            }
        }
        guard let days = calendar.dateComponents([.day], from: start, to: today).day,
              LocalCourse.teachingWeeks.contains(days / 7 + 1) else { return .outOfRange }
        return .week(days / 7 + 1)
    }

    /// Resolve a document without a selection for callers that still use automatic detection.
    public static func calculate(now: Date, document: TermsDocument) -> TeachingWeek {
        guard document.schemaVersion == 1, document.timeZone == "Asia/Shanghai" else { return .outOfRange }
        var result: TeachingWeek?
        var upcoming = false
        for term in document.terms {
            guard let start = CampusCalendar.date(term.week1Monday) else {
                if term.week1Monday != nil || term.confirmed { return .outOfRange }
                continue
            }
            guard CampusCalendar.weekday(start) == 1 else { return .outOfRange }
            if now < start {
                upcoming = true
                continue
            }
            if let rawEnd = term.endExclusive {
                guard let end = CampusCalendar.date(rawEnd) else { return .outOfRange }
                if now >= end { continue }
            }
            let calendar = CampusCalendar.calendar
            guard let days = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: now)).day,
                  LocalCourse.teachingWeeks.contains(days / 7 + 1) else { continue }
            guard result == nil else { return .outOfRange }
            result = term.confirmed ? .week(days / 7 + 1) : .unconfirmed(termId: term.id)
        }
        return result ?? (upcoming ? .beforeTerm : .outOfRange)
    }
}
