import Foundation
import WikiContract
import WikiCore

extension SchoolParsers {
    private struct Meeting: Hashable {
        let name, teacher, location: String
        let day: Int
        let weeks, sections: String
        var detail = ""
    }

    /// The same lesson at the same time, however its cell was formatted.
    private struct Lesson: Hashable {
        let name, teacher, location, detail: String
        let day: Int
        let weeks: [Int]
        let sections: ClosedRange<Int>
    }

    /// `online` is a live portal answer. It has to say which semester it describes, while a
    /// saved file or fixture may leave that out.
    public static func timetable(_ source: String, termId: String, campus: CampusID,
                                 online: Bool = false) throws -> SchoolSyncedTimetable {
        guard validTerm(termId) else { throw SchoolSyncError.parseFailure }
        let trace = SchoolSyncTrace.current
        let meetings: [Meeting]
        let notes: [String]
        if source.trimmed.hasPrefix("{") {
            let result = try payload(WebScheduleResult.self, source: source)
            guard ["wust", "wust-local"].contains(result.provider),
                  result.schoolYear.map({ $0 == termId.dropLast(2) }) ?? true,
                  result.semester.map({ $0 == termId.suffix(1) }) ?? true,
                  !online || (result.schoolYear != nil && result.semester != nil) else {
                throw SchoolSyncError.at(.unverifiedSource, .parseFailure)
            }
            trace?.enter(.scheduleGrid)
            notes = (result.notes ?? []).map(\.trimmed).filter { !$0.isEmpty }
            meetings = result.lessons.map { row in
                var sections = row.sectionsRaw
                if sections.isEmpty, let start = row.startSection {
                    if let end = row.endSection {
                        sections = "\(start)-\(end)"
                    } else if let length = row.length {
                        if let end = ScheduleParser.sectionsFromRange(start: start, length: length)?.first?.last {
                            sections = "\(start)-\(end)"
                        } else {
                            sections = "\(start) 起，共 \(length) 节"
                        }
                    } else { sections = "\(start)" }
                }
                return Meeting(name: row.name, teacher: row.teacher, location: row.location, day: row.day,
                               weeks: row.weeksRaw, sections: sections)
            }
        } else {
            let document = try PortalHTML.parse(source)
            trace?.enter(.scheduleGrid)
            trace?.flag(.grid, document.descendants("table").contains { $0["id"] == "kbtable" })
            do { (meetings, notes) = try grid(document) } catch { throw SchoolSyncError.at(.gridShape, .parseFailure) }
        }
        guard meetings.count <= 2_000, notes.count <= 100, notes.allSatisfy({ $0.count <= 2_000 }) else {
            throw SchoolSyncError.at(.gridShape, .parseFailure)
        }
        var courses: [LocalCourse] = []
        var seen = Set<Meeting>()
        var lessons = Set<Lesson>()
        for meeting in meetings where seen.insert(meeting).inserted {
            let parsed = periods(meeting.weeks)
            let color = LocalCourse.colors[(seen.count - 1) % LocalCourse.colors.count]
            for range in spans(meeting.sections) {
                guard courses.count < 2_000, !meeting.name.trimmed.isEmpty, ContractValidator.isDay(meeting.day) else {
                    throw SchoolSyncError.at(.gridShape, .parseFailure)
                }
                // Only drop a repeat whose time is understood. Unreadable rows stay for review.
                if let parsed, range.lowerBound > 0,
                   !lessons.insert(Lesson(name: meeting.name, teacher: meeting.teacher, location: meeting.location,
                                          detail: meeting.detail, day: meeting.day, weeks: parsed,
                                          sections: range)).inserted { continue }
                let course = try LocalCourse(
                    id: rowID(term: termId, index: courses.count, grade: false),
                    name: meeting.name, teacher: meeting.teacher, location: meeting.location, day: meeting.day,
                    startSection: range.lowerBound, endSection: range.upperBound, weeksRaw: meeting.weeks,
                    parsedWeeks: parsed, sectionsRaw: meeting.sections, campus: campus, termId: termId,
                    colorToken: color, note: meeting.detail, source: .schoolSynced
                )
                courses.append(course)
            }
        }
        return SchoolSyncedTimetable(termId: termId, courses: courses, notes: notes)
    }

    private static func periods(_ raw: String) -> [Int]? {
        guard raw.utf16.count <= 300 else { return nil }
        let raw = ScheduleParser.compact(raw)
        func parse(_ part: String) -> [Int]? {
            ScheduleParser.teachingWeeks(part.replacingOccurrences(of: "(周)", with: "")
                .replacingOccurrences(of: "（周）", with: ""))
        }
        // A trailing parity applies to the entire list unless individual ranges
        // have their own markers. A single unknown segment makes the row pending.
        let pieces = raw.components(separatedBy: CharacterSet(charactersIn: ",，、;；"))
        if !pieces.dropLast().contains(where: { $0.contains("周") || $0.contains("单") || $0.contains("双") }),
           let weeks = parse(raw) {
            return weeks
        }
        var combined = Set<Int>()
        for part in pieces {
            guard let weeks = parse(part.trimmed) else { return nil }
            combined.formUnion(weeks)
        }
        return combined.isEmpty ? nil : combined.sorted()
    }

    private static func spans(_ raw: String) -> [ClosedRange<Int>] {
        var value = ScheduleParser.compact(raw)
        if value.hasPrefix("第") { value.removeFirst() }
        if value.hasSuffix("节") { value.removeLast() }
        guard let groups = ScheduleParser.parseSections(value) else { return [0...0] }
        var ranges: [ClosedRange<Int>] = []
        for section in Set(groups.joined()).sorted() {
            if let last = ranges.last, last.upperBound + 1 == section {
                ranges[ranges.count - 1] = last.lowerBound...section
            } else {
                ranges.append(section...section)
            }
        }
        return ranges.isEmpty ? [0...0] : ranges
    }

    private static func grid(_ document: PortalHTML) throws -> ([Meeting], [String]) {
        let table = try document.one("table", id: "kbtable")
        let rows = table.tableRows.filter { !$0.cells.isEmpty || !$0.text.isEmpty }
        guard let header = rows.first,
              header.cells.map(\.text).dropFirst() == ["星期一", "星期二", "星期三", "星期四", "星期五", "星期六", "星期日"] else {
            throw SchoolSyncError.parseFailure
        }
        var result: [Meeting] = []
        var notes: [String] = []
        var lines = 0
        for row in rows.dropFirst() {
            let cells = row.cells
            if cells.first?.text.hasPrefix("备注") == true {
                // These have no weekday to place them on. Keep the school's own words.
                notes += cells.dropFirst().map(\.rendered).filter { !$0.isEmpty }
                continue
            }
            // A merged cell would silently move every later day by one column.
            guard cells.count == 8, cells.allSatisfy({ ($0["colspan"] ?? "1") == "1" }),
                  cells.dropFirst().allSatisfy({ ($0["rowspan"] ?? "1") == "1" }) else {
                throw SchoolSyncError.parseFailure
            }
            lines += 1
            for day in 1...7 {
                let blocks = cells[day].descendants().filter { $0.hasClass("kbcontent") && !$0.hasClass("sykb2") }
                guard blocks.count == 1, let block = blocks.first, block.closed else { throw SchoolSyncError.parseFailure }
                result += try meetings(in: block, day: day)
            }
        }
        guard lines > 0 else { throw SchoolSyncError.parseFailure }
        return (result, notes)
    }

    private static func fieldName(_ title: String?) -> String? {
        guard let title else { return nil }
        let name = title.filter { !$0.isWhitespace }.replacingOccurrences(of: "（", with: "(")
            .replacingOccurrences(of: "）", with: ")")
        return name.isEmpty ? nil : name
    }

    private static let fieldNames: Set<String> = ["老师", "教室", "周次(节次)", "课程编号", "分组名", "课堂名称"]

    private static func meetings(in block: PortalHTML, day: Int) throws -> [Meeting] {
        var names: [String] = []
        var fields: [String: [String]] = [:]
        var records: [Meeting] = []
        func finish() throws {
            if names.isEmpty, fields.isEmpty { return }
            let times = fields["周次(节次)"] ?? []
            guard !names.isEmpty, times.count == 1, let stamp = times.first else { throw SchoolSyncError.parseFailure }
            let weeks: String
            let sections: String
            if let bracket = stamp.firstIndex(where: { "[【［".contains($0) }),
               let last = stamp.last, "]】］".contains(last) {
                weeks = String(stamp[..<bracket]).trimmed
                sections = String(stamp[stamp.index(after: bracket)...].dropLast()).trimmed
            } else {
                // Preserve a new or ambiguous time grammar in the pending list.
                weeks = stamp
                sections = ""
            }
            func field(_ name: String) -> String { fields[name]?.joined(separator: " ") ?? "" }
            let detail = ["课程编号", "分组名", "课堂名称"].map(field).filter { !$0.isEmpty }.joined(separator: " · ")
            records.append(Meeting(name: names.joined(separator: " "), teacher: field("老师"),
                                   location: field("教室"), day: day, weeks: weeks, sections: sections, detail: detail))
            names.removeAll()
            fields.removeAll()
        }
        // Inline markup may split one name into several nodes. A break or a field ends it.
        var open = false
        var gap = false
        func read(_ part: PortalHTML) throws {
            if part.tag == "br" { open = false; return }
            let title = fieldName(part["title"])
            // A layout wrapper around the titled values is not part of the course name.
            if !(title.map(fieldNames.contains) ?? false),
               part.descendants().contains(where: { fieldName($0["title"]) != nil }) {
                for child in part.children { try read(child) }
                return
            }
            if let title {
                fields[title, default: []].append(part.rendered)
                open = false
                return
            }
            let text = part.tag.isEmpty ? part.raw : part.rendered
            let lines = text.replacingOccurrences(of: "-{5,}", with: "\u{1F}", options: .regularExpression)
                .components(separatedBy: "\u{1F}")
            for (index, line) in lines.enumerated() {
                if index > 0 { try finish(); open = false }
                let value = line.trimmed
                let spaced = gap || line.first?.isWhitespace == true
                gap = line.last?.isWhitespace == true
                if value.isEmpty { continue }
                if value.hasPrefix("(分组") || value.hasPrefix("（分组") {
                    fields["分组名", default: []].append(value)
                    open = false
                } else if open, let last = names.popLast() {
                    names.append(last + (spaced ? " " : "") + value)
                } else {
                    names.append(value)
                    open = true
                }
            }
        }
        for part in block.children { try read(part) }
        try finish()
        return records
    }
}

extension PortalHTML {
    var cells: [PortalHTML] { children.filter { $0.tag == "th" || $0.tag == "td" } }
}
