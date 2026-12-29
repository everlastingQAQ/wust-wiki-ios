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

    public static func timetable(_ source: String, termId: String, campus: CampusID) throws -> SchoolSyncedTimetable {
        guard validTerm(termId) else { throw SchoolSyncError.parseFailure }
        let meetings: [Meeting]
        if source.trimmed.hasPrefix("{") {
            let result = try payload(WebScheduleResult.self, source: source)
            guard ["wust", "wust-local"].contains(result.provider),
                  result.schoolYear.map({ $0 == termId.dropLast(2) }) ?? true,
                  result.semester.map({ $0 == termId.suffix(1) }) ?? true else {
                throw SchoolSyncError.parseFailure
            }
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
            meetings = try grid(PortalHTML.parse(source))
        }
        guard meetings.count <= 2_000 else { throw SchoolSyncError.parseFailure }
        var courses: [LocalCourse] = []
        var seen = Set<Meeting>()
        for meeting in meetings where seen.insert(meeting).inserted {
            let parsed = periods(meeting.weeks)
            let color = LocalCourse.colors[(seen.count - 1) % LocalCourse.colors.count]
            for range in spans(meeting.sections) {
                guard courses.count < 2_000, !meeting.name.trimmed.isEmpty, ContractValidator.isDay(meeting.day) else {
                    throw SchoolSyncError.parseFailure
                }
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
        return SchoolSyncedTimetable(termId: termId, courses: courses)
    }

    private static func periods(_ raw: String) -> [Int]? {
        guard raw.utf16.count <= 300 else { return nil }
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
        var value = raw.trimmed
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

    private static func grid(_ document: PortalHTML) throws -> [Meeting] {
        let table = try document.one("table", id: "kbtable")
        let rows = table.descendants("tr")
        guard let header = rows.first,
              header.cells.map(\.text).dropFirst() == ["星期一", "星期二", "星期三", "星期四", "星期五", "星期六", "星期日"] else {
            throw SchoolSyncError.parseFailure
        }
        var result: [Meeting] = []
        var lines = 0
        for row in rows.dropFirst() {
            let cells = row.cells
            if cells.first?.text.hasPrefix("备注") == true { continue }
            guard cells.count == 8 else { throw SchoolSyncError.parseFailure }
            lines += 1
            for day in 1...7 {
                let blocks = cells[day].descendants().filter { $0.hasClass("kbcontent") && !$0.hasClass("sykb2") }
                guard blocks.count == 1, let block = blocks.first, block.closed else { throw SchoolSyncError.parseFailure }
                result += try meetings(in: block, day: day)
            }
        }
        guard lines > 0 else { throw SchoolSyncError.parseFailure }
        return result
    }

    private static func meetings(in block: PortalHTML, day: Int) throws -> [Meeting] {
        var names: [String] = []
        var fields: [String: [String]] = [:]
        var records: [Meeting] = []
        func finish() throws {
            if names.isEmpty, fields.isEmpty { return }
            let times = fields["周次(节次)"] ?? fields["周次（节次）"] ?? []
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
        for part in block.children {
            if part.tag == "br" { continue }
            if let title = part["title"] {
                fields[title, default: []].append(part.text)
            } else {
                let lines = part.text.replacingOccurrences(of: "-{5,}", with: "\u{1F}", options: .regularExpression)
                    .components(separatedBy: "\u{1F}")
                for (index, line) in lines.enumerated() {
                    if index > 0 { try finish() }
                    let value = line.trimmed
                    if value.hasPrefix("(分组") || value.hasPrefix("（分组") {
                        fields["分组名", default: []].append(value)
                    } else if !value.isEmpty {
                        names.append(value)
                    }
                }
            }
        }
        try finish()
        return records
    }
}

extension PortalHTML {
    var cells: [PortalHTML] { children.filter { $0.tag == "th" || $0.tag == "td" } }
}
