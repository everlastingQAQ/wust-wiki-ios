import Foundation
import WikiContract

public struct ScheduleImportPreview: Sendable {
    public let sourceTerm: String?
    public let targetTerm: String
    public let courses: [LocalCourse]
    public let duplicateCount: Int
    public let conflictingIDs: Set<UUID>
    public var newCount: Int { courses.count }
    public var conflictCount: Int { conflictingIDs.count }
    public var unconfirmedCourses: [LocalCourse] { courses.filter(\.needsConfirmation) }
    public var unconfirmedCount: Int { unconfirmedCourses.count }
}

public enum ScheduleImportEngine {
    public static let maxBytes = 2_000_000
    public static let maxLessons = 2_000

    public enum Failure: Error, Equatable, Sendable {
        case tooLarge, tooManyLessons, invalidFile, unsupportedVersion, unsupportedProvider, credentials, schoolRows
    }

    /// The caller selects a destination term before confirming. Nothing is written during preview.
    /// `school` rows only take part in the conflict check. They are never duplicates or written.
    public static func preview(data: Data, existing: [LocalCourse], school: [LocalCourse] = [], targetTerm: String,
                               campus: CampusID) throws -> ScheduleImportPreview {
        guard data.count <= maxBytes else { throw Failure.tooLarge }
        guard !targetTerm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.invalidFile
        }
        try checkKeys(root)
        let sourceTerm: String?
        let incoming: [LocalCourse]
        let decoder = JSONDecoder()
        do {
            if root["schemaVersion"] != nil {
                guard let rows = root["courses"] as? [Any], root["result"] == nil else { throw Failure.invalidFile }
                guard rows.count <= maxLessons else { throw Failure.tooManyLessons }
                let bundle = try decoder.decode(ScheduleExportBundle.self, from: data)
                guard bundle.schemaVersion == 1 else { throw Failure.unsupportedVersion }
                guard bundle.courses.count <= maxLessons else { throw Failure.tooManyLessons }
                guard !bundle.termId.isEmpty, bundle.courses.allSatisfy({ $0.termId == bundle.termId }) else {
                    throw Failure.invalidFile
                }
                // An account's rows belong to its scoped cache. A file cannot introduce them.
                guard bundle.courses.allSatisfy({ $0.source != .schoolSynced }) else { throw Failure.schoolRows }
                sourceTerm = clean(bundle.termId)
                incoming = try bundle.courses.map { row in
                    let weeks = clean(row.weeksRaw)
                    // Never trust a derived array that contradicts the user's original text.
                    let parsed = ScheduleParser.teachingWeeks(weeks)
                    // A copy into a different term needs its own identity. Repeated copies are
                    // still caught by the target term's semantic duplicate check.
                    let id = row.termId == targetTerm ? row.id : UUID()
                    return try LocalCourse(id: id, name: clean(row.name), teacher: clean(row.teacher),
                        location: clean(row.location), day: row.day, startSection: row.startSection,
                        endSection: row.endSection, weeksRaw: weeks, parsedWeeks: parsed == row.parsedWeeks ? parsed : nil,
                        sectionsRaw: clean(row.sectionsRaw), campus: row.campus, termId: targetTerm,
                        colorToken: row.colorToken, note: clean(row.note, multiline: true), source: .imported)
                }
            } else {
                guard let result = root["result"] as? [String: Any], let rows = result["lessons"] as? [Any] else {
                    throw Failure.invalidFile
                }
                guard result["provider"] as? String == "wust" else { throw Failure.unsupportedProvider }
                guard rows.count <= maxLessons else { throw Failure.tooManyLessons }
                let snapshot = try decoder.decode(WebScheduleSnapshot.self, from: data)
                // Validate the decoded projection as well as the preflight. Foundation parsers
                // can resolve duplicate JSON members differently.
                guard snapshot.result.provider == "wust" else { throw Failure.unsupportedProvider }
                guard snapshot.result.lessons.count <= maxLessons else { throw Failure.tooManyLessons }
                guard snapshot.version > 0 else { throw Failure.unsupportedVersion }
                let year = snapshot.result.schoolYear
                let semester = snapshot.result.semester
                if let year, let semester, year.wholeMatch(of: /[0-9]{4}-[0-9]{4}/) != nil,
                   ["1", "2"].contains(semester) {
                    sourceTerm = "\(year)-\(semester)"
                } else {
                    sourceTerm = nil
                }
                incoming = try convert(snapshot.result.lessons, term: targetTerm, campus: campus)
            }
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.invalidFile
        }

        let selected = existing.filter { $0.termId == targetTerm }
        var ids = Set(existing.map(\.id))
        var keys = Set(selected.map(CourseKey.init))
        var additions = [LocalCourse]()
        for course in incoming {
            guard !ids.contains(course.id), keys.insert(CourseKey(course)).inserted else { continue }
            ids.insert(course.id)
            additions.append(course)
        }
        return ScheduleImportPreview(sourceTerm: sourceTerm, targetTerm: targetTerm, courses: additions,
            duplicateCount: incoming.count - additions.count,
            conflictingIDs: conflicts(selected + school.filter { $0.termId == targetTerm }, additions))
    }

    private static func clean(_ text: String, multiline: Bool = false) -> String {
        let scalars = text.unicodeScalars.filter {
            (multiline && $0 == "\n") || !CharacterSet.controlCharacters.contains($0)
        }
        return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let sensitiveKeys = [
        "credential", "token", "password", "passwd", "passcode", "pwd", "cookie", "secret", "apikey",
        "session", "authorization", "authentication", "oauth", "bearer", "username", "userid", "studentid",
        "studentnumber", "studentno", "account", "login", "jwt", "登录", "密码", "学号", "凭据"
    ]

    /// Check the whole input, even fields the allowlisted decoder never projects.
    private static func checkKeys(_ value: Any, depth: Int = 0) throws {
        guard depth < 64 else { throw Failure.invalidFile }
        if let fields = value as? [String: Any] {
            for (key, child) in fields {
                if key == "colorToken", let color = child as? String, LocalCourse.colors.contains(color) { continue }
                let normalized = key.precomposedStringWithCompatibilityMapping.lowercased().filter(\.isLetter)
                if ["auth", "sid", "uid", "ticket"].contains(normalized) ||
                    sensitiveKeys.contains(where: normalized.contains) { throw Failure.credentials }
                try checkKeys(child, depth: depth + 1)
            }
        } else if let array = value as? [Any] {
            for child in array { try checkKeys(child, depth: depth + 1) }
        }
    }

    private static func convert(_ lessons: [WebScheduleLesson], term: String, campus: CampusID) throws -> [LocalCourse] {
        var courses: [LocalCourse] = []
        for (index, lesson) in lessons.enumerated() {
            let weeks = clean(lesson.weeksRaw)
            let parsed = ScheduleParser.teachingWeeks(weeks)
            let name = clean(lesson.name)
            let teacher = clean(lesson.teacher)
            let location = clean(lesson.location)
            let raw = clean(lesson.sectionsRaw)
            let spans = sectionSpans(lesson, raw: raw)
            // A disjoint meeting is a separate editable row. Invalid text produces one pending row.
            guard spans.count <= maxLessons - courses.count else { throw Failure.tooManyLessons }
            for span in spans {
                let sections = spans.count > 1 ? "\(span.start)-\(span.end)" : raw
                let course = try LocalCourse(name: name, teacher: teacher, location: location,
                    day: lesson.day, startSection: span.start, endSection: span.end,
                    weeksRaw: weeks, parsedWeeks: parsed, sectionsRaw: sections,
                    campus: campus, termId: term, colorToken: LocalCourse.colors[index % LocalCourse.colors.count],
                    source: .imported)
                courses.append(course)
            }
        }
        return courses
    }

    private static func sectionSpans(_ lesson: WebScheduleLesson, raw: String) -> [(start: Int, end: Int)] {
        if !raw.isEmpty {
            let text = raw.replacingOccurrences(of: "第", with: "").replacingOccurrences(of: "节", with: "")
            guard let groups = ScheduleParser.parseSections(text) else { return [(0, 0)] }
            var result: [(start: Int, end: Int)] = []
            for section in Set(groups.joined()).sorted() {
                if let last = result.last, last.end + 1 == section {
                    result[result.count - 1].end = section
                } else {
                    result.append((section, section))
                }
            }
            return result
        }
        guard let start = lesson.startSection else { return [(0, 0)] }
        if let end = lesson.endSection { return [(start, end)] }
        if let length = lesson.length, let end = ScheduleParser.sectionsFromRange(start: start, length: length)?.first?.last {
            return [(start, end)]
        }
        return [(0, 0)]
    }

    /// Compare semantic slots, never display colors, local IDs, or source-specific spelling.
    private struct CourseKey: Hashable {
        let name, teacher, location, weeks, sections: String
        let day: Int

        init(_ course: LocalCourse) {
            name = clean(course.name)
            teacher = clean(course.teacher)
            location = clean(course.location)
            day = course.day
            weeks = course.parsedWeeks?.map(String.init).joined(separator: ",") ?? clean(course.weeksRaw)
            sections = course.hasValidSections ? "\(course.startSection)-\(course.endSection)" : clean(course.sectionsRaw)
        }
    }

    /// Count each new conflicting row once, even if it overlaps on several days or weeks.
    private static func conflicts(_ existing: [LocalCourse], _ additions: [LocalCourse]) -> Set<UUID> {
        // One bit per section (1–30), keyed by teaching week and weekday.
        var occupied = [Int: UInt32]()
        var overlaps = [Int: UInt32]()
        func mask(_ course: LocalCourse) -> UInt32 {
            let upper = UInt32(1) << course.endSection
            let lower = UInt32(1) << (course.startSection - 1)
            return (upper - 1) ^ (lower - 1)
        }
        for course in existing + additions where !course.needsConfirmation {
            let bits = mask(course)
            for week in course.parsedWeeks ?? [] {
                let key = week * 7 + course.day
                overlaps[key, default: 0] |= occupied[key, default: 0] & bits
                occupied[key, default: 0] |= bits
            }
        }
        var ids: Set<UUID> = []
        for course in additions where !course.needsConfirmation {
            let bits = mask(course)
            if course.parsedWeeks?.contains(where: { overlaps[$0 * 7 + course.day, default: 0] & bits != 0 }) == true {
                ids.insert(course.id)
            }
        }
        return ids
    }
}
