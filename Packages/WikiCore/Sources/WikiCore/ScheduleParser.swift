import Foundation
import WikiContract

public enum ScheduleParser {
    public static func parseWeeks(_ raw: String) -> [Int]? {
        guard raw.utf16.count <= 300 else { return nil }
        var text = normalize(raw).replacingOccurrences(of: "周", with: "")
        var parity: Int?
        for (suffix, value) in [("（单）", 1), ("（双）", 0), ("(单)", 1), ("(双)", 0), ("单", 1), ("双", 0)] {
            if text.hasSuffix(suffix) {
                text.removeLast(suffix.count)
                parity = value
                break
            }
        }
        text = text.replacingOccurrences(of: "～", with: "-").replacingOccurrences(of: "~", with: "-")
        guard let ranges = parseRanges(text, limit: 60) else { return nil }
        let weeks = Set(ranges.joined()).sorted()
        guard let parity else { return weeks }
        return weeks.filter { $0 % 2 == parity }
    }

    /// The timetable only offers weeks 1–25. Never hide an out-of-window row as an empty result.
    public static func teachingWeeks(_ raw: String) -> [Int]? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacing(/第(?=\s*[0-9])/, with: "")
        guard let weeks = parseWeeks(text), !weeks.isEmpty,
              weeks.allSatisfy(LocalCourse.teachingWeeks.contains) else { return nil }
        return weeks
    }

    public static func parseSections(_ raw: String) -> [[Int]]? {
        guard raw.utf16.count <= 300 else { return nil }
        return parseRanges(normalize(raw), limit: 30)
    }

    public static func sectionsFromRange(start: Int, length: Int) -> [[Int]]? {
        guard (1...30).contains(start), (1...(31 - start)).contains(length) else { return nil }
        return [Array(start..<(start + length))]
    }

    /// Drop spaces around punctuation and units. A space between two digits is a missing
    /// separator, never part of one number, so it stays and keeps the text unreadable.
    public static func compact(_ raw: String) -> String {
        var result = ""
        var gap = false
        for character in raw {
            if character.isWhitespace { gap = true; continue }
            if gap, result.last?.isNumber == true, character.isNumber { result.append(" ") }
            gap = false
            result.append(character)
        }
        return result
    }

    private static func normalize(_ raw: String) -> String {
        compact(raw).replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "、", with: ",")
            .replacingOccurrences(of: "—", with: "-")
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "至", with: "-")
    }

    private static func parseRanges(_ raw: String, limit: Int) -> [[Int]]? {
        var result: [[Int]] = []
        for part in raw.split(separator: ",", omittingEmptySubsequences: false) {
            let bounds = part.split(separator: "-", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard (1...2).contains(bounds.count),
                  bounds.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
                  let first = Int(bounds[0]), let last = Int(bounds[bounds.count - 1]),
                  first >= 1, last <= limit, first <= last else { return nil }
            result.append(Array(first...last))
        }
        return result
    }

    // Sweep a connected component as a unit. Each item needs the peak number
    // of simultaneous columns, including intervals ending at this start.
    public static func conflictColumnCounts(for items: [(start: Int, end: Int)]) -> [Int] {
        var counts = Array(repeating: 1, count: items.count)
        var activeEnds: [Int] = []
        var group: [Int] = []
        var peak = 0
        for index in items.indices.sorted(by: { items[$0].start < items[$1].start }) {
            let item = items[index]
            activeEnds.removeAll { $0 < item.start }
            if activeEnds.isEmpty {
                for member in group { counts[member] = peak }
                group.removeAll(keepingCapacity: true)
                peak = 0
            }
            activeEnds.append(item.end)
            peak = max(peak, activeEnds.count)
            group.append(index)
        }
        for member in group { counts[member] = peak }
        return counts
    }
}
