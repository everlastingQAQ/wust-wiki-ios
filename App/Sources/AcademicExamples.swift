import Foundation
import WikiContract
import WikiCore

/// Entirely synthetic. No school accounts or real student records are used for previews or tests.
enum AcademicExamples {
    static func courses(termId: String, campus: CampusID) -> [LocalCourse] {
        let rows: [(name: String, teacher: String, place: String, day: Int, start: Int, weeks: String, color: String)] = [
            ("高等数学", "林老师", "教一楼 203", 1, 1, "1-16周", "blue"),
            ("大学英语", "周老师", "教二楼 401", 1, 3, "1-16周", "teal"),
            ("程序设计", "沈老师", "实验楼 305", 1, 5, "1-12周", "indigo"),
            ("工程制图", "陈老师", "教三楼 211", 2, 3, "1-16周", "orange"),
            ("大学体育", "方老师", "东区操场", 2, 7, "1-16周", "teal"),
            ("高等数学", "林老师", "教一楼 203", 3, 1, "1-16周", "blue"),
            ("物理实验", "曹老师", "实验楼 204", 3, 5, "1-16周(双)", "purple"),
            ("大学英语", "周老师", "教二楼 401", 4, 3, "1-16周", "teal"),
            ("程序设计", "沈老师", "实验楼 305", 4, 7, "1-12周", "indigo"),
            ("大学物理", "曹老师", "教一楼 301", 5, 1, "1-16周", "purple"),
            ("艺术鉴赏", "夏老师", "教三楼 105", 5, 5, "1-8周", "pink"),
            ("工程制图", "陈老师", "教三楼 211", 5, 5, "1-16周(双)", "orange"),
            ("实践活动", "方老师", "活动中心", 6, 3, "另行通知", "teal"),
            // Grey in week 2, because they run in other weeks.
            ("形势与政策", "夏老师", "教二楼 108", 4, 5, "1-16周(单)", "pink"),
            ("创新实践", "方老师", "实验楼 401", 6, 3, "6-9周", "purple"),
            // Hidden behind 工程制图 and 程序设计 in week 2, which get a folded corner.
            ("金工实习", "陈老师", "工程训练中心", 2, 3, "17-18周", "blue"),
            ("课程设计", "沈老师", "实验楼 305", 4, 7, "13-16周", "pink")
        ]
        return rows.compactMap { row in
            try? LocalCourse(name: row.name, teacher: row.teacher, location: row.place, day: row.day,
                             startSection: row.start, endSection: row.start + 1, weeksRaw: row.weeks,
                             parsedWeeks: ScheduleParser.teachingWeeks(row.weeks), campus: campus, termId: termId,
                             colorToken: row.color, note: "虚构示例")
        }
    }

    static var grades: [LocalGradeEntry] {
        let first = "2025-2026-1"
        let second = "2025-2026-2"
        return [
            LocalGradeEntry(term: first, code: "MATH01", name: "高等数学", credit: "4", point: "2.5", scoreText: "75"),
            LocalGradeEntry(term: first, code: "EN01", name: "大学英语", credit: "3", point: "3.5", scoreText: "85"),
            LocalGradeEntry(term: second, code: "MATH01", name: "高等数学", credit: "4", point: "3.8",
                            attemptType: .retake, scoreText: "88"),
            LocalGradeEntry(term: second, code: "CS01", name: "程序设计", credit: "3.5", point: "4", scoreText: "90"),
            LocalGradeEntry(term: second, code: "ART01", name: "艺术鉴赏", credit: "1", point: "", scoreText: "合格")
        ]
    }
}
