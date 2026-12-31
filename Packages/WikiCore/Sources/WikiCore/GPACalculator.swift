import Foundation
import WikiContract

public enum GPACalculator {
    public enum Policy: Sendable { case allAttempts, latestAttempt }
    public enum SkipReason: Equatable, Sendable { case invalidCredit, invalidPoint, invalidCreditAndPoint }

    public struct Summary: Sendable {
        public let allAttempts, latestAttempt: Result?
        public let skipped: [UUID: SkipReason]
        /// The rows behind `latestAttempt`, even while other courses still need a decision.
        public let latestIDs: Set<UUID>
        /// Equally ranked attempts with different results. Only the person can choose between them.
        public let unresolved: [[UUID]]
    }

    public static func summarize(_ entries: [LocalGradeEntry]) -> Summary {
        var skipped: [UUID: SkipReason] = [:]
        let attempts = entries.map { entry in
            if let reason = skipReason(credit: entry.credit, point: entry.point) {
                skipped[entry.id] = reason
            }
            let kind: Kind = switch entry.attemptType {
            case .regular: .regular
            case .retake: .retake
            case .makeup: .makeup
            }
            return Attempt(code: entry.code, term: entry.term, credit: entry.credit, point: entry.point,
                           replacementTerm: entry.replacementTerm, kind: kind)
        }
        let latest = resolve(grades(attempts))
        return Summary(allAttempts: calculate(attempts, policy: .allAttempts),
                       latestAttempt: calculate(attempts, policy: .latestAttempt), skipped: skipped,
                       latestIDs: Set(latest.selected.map { entries[$0.index].id }),
                       unresolved: latest.unresolved.map { $0.map { entries[$0.index].id } })
    }

    public static func skipReason(credit: String, point: String) -> SkipReason? {
        switch ((number(credit) ?? 0) > 0, number(point) != nil) {
        case (true, true): nil
        case (false, true): .invalidCredit
        case (true, false): .invalidPoint
        case (false, false): .invalidCreditAndPoint
        }
    }

    public enum Kind: String, Codable, Sendable { case regular, retake, makeup, resit }

    public struct Attempt: Codable, Sendable {
        public let code, term, credit, point: String
        public let replacementTerm: String?
        public let kind: Kind

        public init(code: String, term: String, credit: String, point: String,
                    replacementTerm: String? = nil, kind: Kind = .regular) {
            self.code = code
            self.term = term
            self.credit = credit
            self.point = point
            self.replacementTerm = replacementTerm
            self.kind = kind
        }

        fileprivate var effectiveTerm: String {
            let value = replacementTerm?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return value.allSatisfy { "-/—".contains($0) } ? term.trimmingCharacters(in: .whitespacesAndNewlines) : value
        }
    }

    public struct Result: Sendable {
        public let gpa, credits: Decimal
        public let count, skipped: Int
    }

    private struct Grade {
        let index: Int
        let attempt: Attempt
        let credit, point: Decimal
    }

    private static func number(_ raw: String) -> Decimal? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), value.utf8.count <= 18,
              parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func grades(_ attempts: [Attempt]) -> [Grade] {
        attempts.enumerated().compactMap { index, row in
            guard let credit = number(row.credit), credit > 0, let point = number(row.point) else { return nil }
            return Grade(index: index, attempt: row, credit: credit, point: point)
        }
    }

    /// The order of the input never decides between attempts.
    private static func resolve(_ valid: [Grade]) -> (selected: [Grade], unresolved: [[Grade]]) {
        var selected: [Grade] = []
        var unresolved: [[Grade]] = []
        let groups = Dictionary(grouping: valid) { $0.attempt.code.trimmingCharacters(in: .whitespacesAndNewlines) }
        for code in groups.keys.sorted() {
            guard let rows = groups[code] else { continue }
            if code.isEmpty || rows.count == 1 {
                selected.append(contentsOf: rows)
                continue
            }
            let terms = rows.map { $0.attempt.effectiveTerm }
            guard terms.allSatisfy({ $0.wholeMatch(of: /[0-9]{4}-[0-9]{4}-[1-2]/) != nil }),
                  let latest = terms.max() else {
                unresolved.append(rows)
                continue
            }
            let sameTerm = rows.filter { $0.attempt.effectiveTerm == latest }
            let replacements = sameTerm.filter { $0.attempt.kind != .regular }
            let choices = replacements.isEmpty ? sameTerm : replacements
            if let grade = choices.first,
               choices.allSatisfy({ $0.point == grade.point && $0.credit == grade.credit }) {
                selected.append(grade)
            } else {
                unresolved.append(choices)
            }
        }
        return (selected, unresolved)
    }

    public static func calculate(_ attempts: [Attempt], policy: Policy) -> Result? {
        let valid = grades(attempts)
        let selected: [Grade]
        switch policy {
        case .allAttempts:
            selected = valid
        case .latestAttempt:
            let latest = resolve(valid)
            guard latest.unresolved.isEmpty else { return nil }
            selected = latest.selected
        }
        let credits = selected.reduce(Decimal.zero) { $0 + $1.credit }
        guard credits > 0 else { return nil }
        let weighted = selected.reduce(Decimal.zero) { $0 + $1.credit * $1.point }
        return Result(gpa: weighted / credits, credits: credits, count: selected.count, skipped: attempts.count - valid.count)
    }
}
