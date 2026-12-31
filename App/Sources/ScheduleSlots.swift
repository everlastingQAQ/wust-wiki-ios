import Foundation
import WikiContract
import WikiCore

/// One place in the week grid: a lesson, several lessons that clash, or a course taught in other weeks.
struct ScheduleSlot: Identifiable, Equatable {
    let day: Int
    let start: Int
    private(set) var end: Int
    private(set) var lessons: [ScheduledLesson]
    private(set) var others: [LocalCourse] = []

    /// Slots of one day never start at the same section.
    var id: String { "\(day).\(start)" }
    var courses: [LocalCourse] { lessons.map(\.course) + others }
    var hasConflict: Bool { lessons.count > 1 }
    /// Some courses taught here in other weeks are not drawn on the tile.
    var hasMore: Bool { lessons.isEmpty ? others.count > 1 : !others.isEmpty }

    /// `lessons` keeps the agenda's order. Lessons that overlap share a slot. A course from another week
    /// joins the slot it overlaps, or takes the free place, and never changes the size of a lesson.
    static func slots(day: Int, week: Int, lessons: [ScheduledLesson], courses: [LocalCourse]) -> [ScheduleSlot] {
        var slots: [ScheduleSlot] = []
        for lesson in lessons {
            let course = lesson.course
            if let last = slots.indices.last, course.startSection <= slots[last].end {
                slots[last].lessons.append(lesson)
                slots[last].end = max(slots[last].end, course.endSection)
            } else {
                slots.append(ScheduleSlot(day: day, start: course.startSection, end: course.endSection,
                                          lessons: [lesson]))
            }
        }
        let others = courses
            .filter { $0.day == day && $0.hasValidSections && $0.parsedWeeks?.contains(week) == false }
            .sorted { ($0.startSection, $0.name) < ($1.startSection, $1.name) }
        for course in others {
            if let index = slots.firstIndex(where: { $0.start <= course.endSection && course.startSection <= $0.end }) {
                slots[index].others.append(course)
            } else {
                slots.append(ScheduleSlot(day: day, start: course.startSection, end: course.endSection,
                                          lessons: [], others: [course]))
            }
        }
        return slots.sorted { $0.start < $1.start }
    }
}

struct ScheduleDay: Identifiable {
    /// 1 is Monday.
    let id: Int
    /// Missing while the first teaching week is unconfirmed.
    let date: Date?
    let lessons: [ScheduledLesson]
    let slots: [ScheduleSlot]

    var title: String { LocalCourse.dayNames[id - 1] }
    var monthAndDay: (month: Int, day: Int)? {
        guard let date else { return nil }
        let parts = CampusCalendar.calendar.dateComponents([.month, .day], from: date)
        guard let month = parts.month, let day = parts.day else { return nil }
        return (month, day)
    }

    static func week(_ week: Int?, monday: Date?, courses: [LocalCourse], times: [[String]]) -> [ScheduleDay] {
        (1...7).map { day in
            let lessons = week.map {
                TodayAgendaEngine.lessons(courses: courses, week: $0, day: day, campusTimes: times)
            } ?? []
            return ScheduleDay(
                id: day,
                date: monday.flatMap { CampusCalendar.calendar.date(byAdding: .day, value: day - 1, to: $0) },
                lessons: lessons,
                slots: week.map { ScheduleSlot.slots(day: day, week: $0, lessons: lessons, courses: courses) } ?? []
            )
        }
    }
}

/// Lessons are taught in pairs of sections, so the grid's time rail shows one range for each pair.
struct SectionBlock: Identifiable {
    let first: Int
    let last: Int
    let start: String?
    let end: String?
    var id: Int { first }

    static func blocks(count: Int, times: [[String]]) -> [SectionBlock] {
        stride(from: 1, through: count, by: 2).map { first in
            let last = min(first + 1, count)
            func clock(_ section: Int, _ index: Int) -> String? {
                guard times.indices.contains(section - 1), times[section - 1].indices.contains(index) else { return nil }
                return times[section - 1][index]
            }
            return SectionBlock(first: first, last: last, start: clock(first, 0), end: clock(last, 1))
        }
    }
}

/// "2026-2027-1" is how the school names a term. People read "2026-2027 第 1 学期".
func termTitle(_ id: String) -> String {
    let parts = id.split(separator: "-")
    guard parts.count == 3 else { return id }
    return "\(parts[0])-\(parts[1]) 第 \(parts[2]) 学期"
}

/// The same term as part of a line of facts: "2026-2027 · 第 1 学期".
func termFacts(_ id: String) -> String {
    let parts = id.split(separator: "-")
    guard parts.count == 3 else { return id }
    return "\(parts[0])-\(parts[1]) · 第 \(parts[2]) 学期"
}

extension LocalCourse {
    /// "1-16周(双)" as people write it: "1–16 周(双)".
    var weeksText: String {
        weeksRaw.replacingOccurrences(of: "-", with: "–")
            .replacingOccurrences(of: " 周", with: "周")
            .replacingOccurrences(of: "周", with: " 周")
            .trimmingCharacters(in: .whitespaces)
    }
}

/// The small timetable on a week chip: which of its seven days by five double periods hold a lesson.
/// A semester with later lessons gets a sixth row, which stands for section 11 and everything after it.
struct WeekMap: Equatable {
    static let regularRows = 5
    /// `day` and `row` count from 1. A row is one pair of sections.
    struct Cell: Hashable { let day, row: Int }
    let cells: Set<Cell>
    let rows: Int
    /// This week is taught after section 10.
    var hasLateLessons: Bool { cells.contains { $0.row > Self.regularRows } }

    init(week: Int, courses: [LocalCourse]) {
        var cells: Set<Cell> = []
        for course in courses where course.hasValidSections && course.parsedWeeks?.contains(week) == true {
            for section in course.startSection...course.endSection {
                cells.insert(Cell(day: course.day, row: min((section + 1) / 2, Self.regularRows + 1)))
            }
        }
        self.cells = cells
        // The same for every week, so the chips keep one scale.
        rows = min(GridMetrics.rows(for: courses), Self.regularRows + 1)
    }
}

/// Chinese text breaks after any character, so a narrow tile would show 高等数 / 学. Text that leaves
/// less than two characters on its last line breaks after two instead, if that helps: 高等 / 数学.
/// `capacity` is how many Chinese characters fit on one line.
func breaksAfterTwo(_ text: String, capacity: CGFloat) -> Bool {
    func lastLine(_ limit: CGFloat) -> CGFloat {
        text.reduce(0) { line, character in
            let width: CGFloat = character.isASCII ? 0.65 : 1
            return line + width > limit ? width : line + width
        }
    }
    return !text.contains(" ") && lastLine(capacity) < 2 && lastLine(2.8) >= 2
}

/// Whole hours read better than "120 分钟".
func durationText(minutes: Int) -> String {
    let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
    if hours == 0 { return "\(rest) 分钟" }
    return rest == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rest) 分钟"
}
