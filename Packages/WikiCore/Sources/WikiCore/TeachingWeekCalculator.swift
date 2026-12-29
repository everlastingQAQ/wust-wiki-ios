import Foundation
import WikiContract

public enum TeachingWeek: Equatable, Sendable {
    case beforeTerm
    case week(Int)
    case outOfRange
    case unconfirmed(termId: String)
}

public enum TeachingWeekCalculator {
    public static func calculate(now: Date, document: TermsDocument) -> TeachingWeek {
        guard document.schemaVersion == 1, document.timeZone == "Asia/Shanghai",
              let zone = TimeZone(identifier: document.timeZone) else { return .outOfRange }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd"
        func parse(_ raw: String?) -> Date? {
            guard let raw, let date = formatter.date(from: raw), formatter.string(from: date) == raw else { return nil }
            return date
        }

        let today = calendar.startOfDay(for: now)
        var result: TeachingWeek?
        var upcoming = false
        for term in document.terms {
            guard let start = parse(term.week1Monday) else {
                if term.week1Monday != nil || term.confirmed { return .outOfRange }
                continue
            }
            guard calendar.component(.weekday, from: start) == 2 else { return .outOfRange }
            if today < start {
                upcoming = true
                continue
            }
            if let end = parse(term.endExclusive) {
                if today >= end { continue }
            } else if term.endExclusive != nil {
                return .outOfRange
            }
            // Even a year-long upstream window cannot authorize spring weeks
            // calculated from an autumn Monday.
            guard let days = calendar.dateComponents([.day], from: start, to: today).day,
                  days < 26 * 7 else { continue }
            guard result == nil else { return .outOfRange }
            result = term.confirmed ? .week(days / 7 + 1) : .unconfirmed(termId: term.id)
        }
        return result ?? (upcoming ? .beforeTerm : .outOfRange)
    }
}
