import Foundation
import WikiContract

public struct ScheduledLesson: Identifiable, Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case upcoming(minutesUntilStart: Int)
        case inProgress(remainingMinutes: Int)
        case finished
        case untimed
    }

    /// A local and a school row may share a UUID.
    public var id: String { course.rowID }
    public let course: LocalCourse
    public let clockRange: String?
    public let status: Status
    public let column: Int
    public let columnCount: Int
    public var hasConflict: Bool { columnCount > 1 }
}

public struct TodayAgenda: Sendable {
    public let teachingWeek: TeachingWeek
    public let weekday: Int
    public let lessons: [ScheduledLesson]
    public let unconfirmedCourses: [LocalCourse]

    public var nextOrCurrentLesson: ScheduledLesson? {
        lessons.first {
            if case .inProgress = $0.status { return true }
            return false
        } ?? lessons.first {
            if case .upcoming = $0.status { return true }
            return false
        }
    }

    /// Includes current/upcoming lessons and lessons whose end time is unknown.
    public var remainingLessons: [ScheduledLesson] { lessons.filter { $0.status != .finished } }
    public var finishedLessons: [ScheduledLesson] { lessons.filter { $0.status == .finished } }
}

public enum TodayAgendaEngine {
    public static func agenda(now: Date, document: TermsDocument?, termId: String, overrides: [UserTermOverride] = [],
                              syncedTerms: [TermDefinition] = [], courses: [LocalCourse], campusTimes: [[String]]) -> TodayAgenda {
        let week = TeachingWeekCalculator.calculate(now: now, document: document, termId: termId,
                                                     overrides: overrides, syncedTerms: syncedTerms)
        let day = CampusCalendar.weekday(now)
        let selected = courses.filter { $0.termId == termId }
        let lessons = week.number.map {
            self.lessons(courses: selected, week: $0, day: day, campusTimes: campusTimes, now: now)
        } ?? []
        return TodayAgenda(teachingWeek: week, weekday: day, lessons: lessons,
                           unconfirmedCourses: selected.filter(\.needsConfirmation))
    }

    /// Pass the selected term's courses. The grid and agenda use the same inclusive interval layout.
    public static func lessons(courses: [LocalCourse], week: Int, day: Int,
                               campusTimes: [[String]], now: Date? = nil) -> [ScheduledLesson] {
        let ordered = courses.filter {
            $0.day == day && $0.hasValidSections && $0.parsedWeeks?.contains(week) == true
        }.sorted {
            if $0.startSection != $1.startSection { return $0.startSection < $1.startSection }
            if $0.endSection != $1.endSection { return $0.endSection < $1.endSection }
            if $0.name != $1.name { return $0.name < $1.name }
            return $0.id.uuidString < $1.id.uuidString
        }
        let counts = ScheduleParser.conflictColumnCounts(for: ordered.map { ($0.startSection, $0.endSection) })
        var columnEnds: [Int] = []
        let minutes = now.map {
            let time = CampusCalendar.calendar.dateComponents([.hour, .minute], from: $0)
            return (time.hour ?? 0) * 60 + (time.minute ?? 0)
        }
        return ordered.enumerated().map { index, course in
            let column = columnEnds.firstIndex { $0 < course.startSection } ?? columnEnds.count
            if column == columnEnds.count {
                columnEnds.append(course.endSection)
            } else {
                columnEnds[column] = course.endSection
            }
            let clock = clock(for: course, campusTimes: campusTimes)
            let status: ScheduledLesson.Status
            if let minutes, let clock {
                if minutes < clock.start {
                    status = .upcoming(minutesUntilStart: clock.start - minutes)
                } else if minutes < clock.end {
                    status = .inProgress(remainingMinutes: clock.end - minutes)
                } else {
                    status = .finished
                }
            } else {
                status = .untimed
            }
            return ScheduledLesson(course: course, clockRange: clock?.label, status: status,
                                   column: column, columnCount: counts[index])
        }
    }

    public static func clockRange(for course: LocalCourse, campusTimes: [[String]]) -> String? {
        clock(for: course, campusTimes: campusTimes)?.label
    }

    private static func clock(for course: LocalCourse, campusTimes: [[String]]) -> (start: Int, end: Int, label: String)? {
        guard course.hasValidSections, course.endSection <= min(10, campusTimes.count) else { return nil }
        let first = campusTimes[course.startSection - 1]
        let last = campusTimes[course.endSection - 1]
        guard first.count == 2, last.count == 2, ContractValidator.isTime(first[0]),
              ContractValidator.isTime(last[1]), first[0] < last[1] else { return nil }
        func minutes(_ time: String) -> Int {
            // Both clock strings have already passed the fixed-width HH:mm check.
            Int(time.prefix(2))! * 60 + Int(time.suffix(2))!
        }
        return (minutes(first[0]), minutes(last[1]), "\(first[0])–\(last[1])")
    }
}
