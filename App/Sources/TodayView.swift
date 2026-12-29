import SwiftUI
import WikiContract
import WikiCore

struct TodayView: View {
    let store: AppStore
    let campus: Campus
    @State private var route: ScheduleRoute?
    @Environment(\.dynamicTypeSize) private var size

    private var dateTitle: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = CampusCalendar.calendar
        formatter.timeZone = CampusCalendar.calendar.timeZone
        formatter.dateFormat = "M月d日 EEEE"
        return formatter.string(from: store.now)
    }

    var body: some View {
        let agenda = store.agenda(campus: campus)
        List {
            Section {
                header(agenda.teachingWeek)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            }
            if store.local.problems[.courses] != nil || store.local.problems[.terms] != nil {
                Section {
                    Label("本机课表暂时无法读取。请在“我的”中查看数据状态。", systemImage: "exclamationmark.triangle")
                }
            } else {
                if agenda.teachingWeek.number == nil {
                    Section { TermNotice(week: agenda.teachingWeek) { route = .terms } }
                }
                if store.courses.isEmpty {
                    Section { EmptySchedule(store: store, campus: campus, route: $route) }
                } else {
                    if let lesson = agenda.nextOrCurrentLesson {
                        Section {
                            Button { route = .detail(lesson.course) } label: {
                                LessonHighlight(lesson: lesson)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("today.highlight")
                        }
                    }
                    if agenda.teachingWeek.number != nil {
                        todayList(agenda)
                    }
                    PendingCourses(courses: agenda.unconfirmedCourses, route: $route)
                    if store.hasExamples { Section { ExampleScheduleNotice(store: store) } }
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 5) {
                    Label("课表离线可用", systemImage: "checkmark.circle")
                        .accessibilityIdentifier("today.offline")
                    Text("学生维护 · 非学校官方应用")
                        .accessibilityIdentifier("today.disclaimer")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(18)
        .navigationTitle("今日")
        .navigationBarTitleDisplayMode(.inline)
        .scheduleSheets($route, store: store, campus: campus)
    }

    private func header(_ week: TeachingWeek) -> some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 6) {
            layout {
                Text(dateTitle).font(.title2.bold())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("today.date")
                Label(campus.title, systemImage: "mappin.and.ellipse")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(campus.title))
                    .accessibilityIdentifier("today.campus")
            }
            Button { route = .terms } label: {
                HStack(spacing: 6) {
                    Text(week.title)
                    Image(systemName: "chevron.down").font(.caption.bold())
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color.accentColor.opacity(0.11), in: Capsule())
                .frame(minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(week.title))
            .accessibilityHint("切换学期或设置第一周")
            .accessibilityIdentifier("today.week")
            .disabled(store.local.problems[.terms] != nil)
        }
        .accessibilityElement(children: .contain)
    }

    private func todayList(_ agenda: TodayAgenda) -> some View {
        Section {
            if agenda.lessons.isEmpty {
                Text(agenda.unconfirmedCourses.isEmpty ? "今天没有课程" : "今天暂无已确认的课程")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(agenda.lessons) { lesson in
                    Button { route = .detail(lesson.course) } label: {
                        CourseRow(course: lesson.course, lesson: lesson)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("today.course.\(lesson.course.startSection)")
                }
            }
        } header: {
            HStack {
                Text("今日课程").accessibilityIdentifier("today.schedule")
                Spacer()
                if !agenda.lessons.isEmpty {
                    Text("已结束 \(agenda.finishedLessons.count)/\(agenda.lessons.count)")
                        .monospacedDigit()
                }
            }
        }
    }
}

private struct LessonHighlight: View {
    let lesson: ScheduledLesson
    @Environment(\.dynamicTypeSize) private var size

    private var status: (title: String, countdown: String) {
        switch lesson.status {
        case .inProgress(let minutes): ("正在上课", "还剩 \(minutes) 分钟")
        case .upcoming(let minutes): ("下一节课", "\(minutes) 分钟后")
        case .finished, .untimed: ("课程", lesson.course.sectionsText)
        }
    }

    var body: some View {
        let course = lesson.course
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        VStack(alignment: .leading, spacing: 12) {
            layout {
                Label(status.title, systemImage: "clock.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(status.countdown)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(course.color.opacity(0.15), in: Capsule())
            }
            Text(course.name).font(.title.bold())
            if course.source == .schoolSynced { SchoolCourseBadge() }
            if let time = lesson.clockRange {
                Text(time).font(.title3.weight(.medium).monospacedDigit())
            }
            layout {
                Label(course.location.isEmpty ? "地点待定" : course.location, systemImage: "mappin")
                if !course.teacher.isEmpty { Label(course.teacher, systemImage: "person") }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            if lesson.hasConflict {
                Label("时间冲突 · \(lesson.columnCount) 门", systemImage: "exclamationmark.triangle")
                    .font(.footnote.weight(.medium))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
