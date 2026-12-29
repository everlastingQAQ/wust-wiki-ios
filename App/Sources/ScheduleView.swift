import SwiftUI
import SchoolSession
import WikiContract
import WikiCore

struct ScheduleView: View {
    let store: AppStore
    @Binding var campus: Campus
    @State private var previewWeek: Int?
    @State private var mode = Mode.grid
    @State private var route: ScheduleRoute?
    @State private var login = false
    @Environment(\.dynamicTypeSize) private var size

    private enum Mode: Hashable { case grid, list }

    private var week: Int? { previewWeek ?? store.teachingWeek.number }
    private var blocked: Bool { store.local.problems[.courses] != nil || store.local.problems[.terms] != nil }

    var body: some View {
        VStack(spacing: 0) {
            controls
                .padding(.horizontal)
                .padding(.bottom, 12)
            Divider()
            GeometryReader { proxy in
                List {
                    if blocked {
                        Section {
                            Label("本机课表暂时无法读取。请在“我的”中查看数据状态。", systemImage: "exclamationmark.triangle")
                        }
                    } else {
                        content(width: proxy.size.width)
                    }
                }
                .listStyle(.insetGrouped)
                .listSectionSpacing(14)
                .contentMargins(.top, 12, for: .scrollContent)
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("课表")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { route = .terms } label: {
                    Text(store.termId).font(.subheadline.monospacedDigit())
                }
                .accessibilityLabel("切换学期，\(store.termId)")
                .disabled(blocked)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { route = .create } label: { Label("新建课程", systemImage: "plus") }
                    .disabled(blocked)
                    .accessibilityIdentifier("schedule.add")
                actions
            }
        }
        .scheduleSheets($route, store: store, campus: campus)
        .sheet(isPresented: $login) { SchoolLoginSheet(store: store, campus: campus) }
        .onChange(of: store.termId) { previewWeek = nil }
        .onChange(of: store.teachingWeek) { old, _ in
            if old.number == nil || previewWeek == old.number { previewWeek = nil }
        }
    }

    @ViewBuilder private func content(width: CGFloat) -> some View {
        let courses = store.courses
        if store.school.busy {
            Section { ProgressView("正在处理教务数据") }
        } else if let failure = store.school.failure, store.school.state != .signedOut {
            Section { Label(failure.schoolMessage, systemImage: "exclamationmark.triangle").font(.subheadline) }
        }
        if store.teachingWeek.number == nil {
            Section { TermNotice(week: store.teachingWeek) { route = .terms } }
        }
        if courses.isEmpty {
            Section { EmptySchedule(store: store, campus: campus, route: $route) }
        } else {
            let times = store.times(campus)
            let days = (1...7).map { day in
                ScheduleDay(id: day, lessons: week.map {
                    TodayAgendaEngine.lessons(courses: courses, week: $0, day: day, campusTimes: times)
                } ?? [])
            }
            if let week, mode == .grid, !size.isAccessibilitySize {
                Section {
                    WeekGridView(days: days, campusTimes: times, availableWidth: width - 24,
                                 today: week == store.teachingWeek.number ? CampusCalendar.weekday(store.now) : nil,
                                 route: $route)
                        .listRowInsets(EdgeInsets(top: 10, leading: 0, bottom: 8, trailing: 0))
                        .listRowBackground(Color.clear)
                } footer: {
                    Text("\(campus.title)作息 · 第 \(week) 周 · 横向滑动可查看其余日期")
                }
            } else {
                DayListView(days: days, week: week, courses: courses, route: $route)
            }
            PendingCourses(courses: courses.filter(\.needsConfirmation), route: $route)
            if store.hasExamples { Section { ExampleScheduleNotice(store: store) } }
        }
    }

    private var controls: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                Button { if let week { previewWeek = week - 1 } } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .disabled((week ?? 1) <= LocalCourse.teachingWeeks.lowerBound)
                .accessibilityLabel("上一周")
                Menu {
                    ForEach(LocalCourse.teachingWeeks, id: \.self) { number in
                        Button { previewWeek = number } label: {
                            if number == week {
                                Label("第 \(number) 周", systemImage: "checkmark")
                            } else {
                                Text("第 \(number) 周")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(week.map { "第 \($0) 周" } ?? "选择周次").font(.headline.monospacedDigit())
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityIdentifier("schedule.week")
                Button { if let week { previewWeek = week + 1 } } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }
                .disabled((week ?? 25) >= LocalCourse.teachingWeeks.upperBound)
                .accessibilityLabel("下一周")
                Spacer(minLength: 4)
                Button("本周") {
                    if store.teachingWeek.number == nil { route = .terms }
                    previewWeek = nil
                }
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("schedule.current")
            }
            if size.isAccessibilitySize {
                Text("辅助字号下显示列表视图")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("schedule.automaticList")
            } else if week != nil {
                Picker("查看方式", selection: $mode) {
                    Text("周视图").tag(Mode.grid)
                    Text("列表视图").tag(Mode.list)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("schedule.mode")
            } else {
                Text("当前显示全部课程，选择周次可预览课表。")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .disabled(blocked)
    }

    private var actions: some View {
        Menu {
            Button {
                if store.school.scope == nil {
                    login = true
                } else {
                    Task { await store.refreshSchoolTimetable(termId: store.termId, campus: campus) }
                }
            } label: { Label("同步教务课表", systemImage: "arrow.triangle.2.circlepath") }
                .disabled(store.school.busy)
                .accessibilityIdentifier("schedule.schoolSync")
            Button { route = .importSchedule } label: { Label("导入课表", systemImage: "square.and.arrow.down") }
                .disabled(blocked)
            Button { route = .exportSchedule } label: { Label("导出课表", systemImage: "square.and.arrow.up") }
                .disabled(blocked || store.manualCourses.isEmpty)
            Button { route = .terms } label: { Label("设置第 1 周", systemImage: "calendar") }
                .disabled(blocked)
            Picker("切换校区", selection: $campus) {
                ForEach(Campus.allCases, id: \.self) { value in Text(value.title).tag(value) }
            }
            .pickerStyle(.menu)
        } label: {
            Label("课表操作", systemImage: "ellipsis.circle")
        }
        .accessibilityIdentifier("schedule.more")
    }
}

struct ScheduleDay: Identifiable {
    let id: Int
    let lessons: [ScheduledLesson]
    var title: String { LocalCourse.dayNames[id - 1] }
}

struct DayListView: View {
    let days: [ScheduleDay]
    let week: Int?
    let courses: [LocalCourse]
    @Binding var route: ScheduleRoute?

    var body: some View {
        ForEach(days) { day in
            Section {
                if week == nil {
                    let rows = courses.filter { $0.day == day.id && !$0.needsConfirmation }
                        .sorted { $0.startSection < $1.startSection }
                    if rows.isEmpty { Text("暂无已确认的课程").foregroundStyle(.secondary) }
                    ForEach(rows) { course in
                        Button { route = .detail(course) } label: {
                            CourseRow(course: course, showWeeks: true)
                        }.buttonStyle(.plain)
                    }
                } else if day.lessons.isEmpty {
                    Text("暂无已确认的课程").foregroundStyle(.secondary)
                } else {
                    ForEach(day.lessons) { lesson in
                        Button { route = .detail(lesson.course) } label: {
                            CourseRow(course: lesson.course, lesson: lesson, showWeeks: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("schedule.lesson.\(day.id).\(lesson.course.startSection)")
                    }
                }
            } header: {
                Text(day.title).accessibilityIdentifier("schedule.day.\(day.id)")
            }
        }
    }
}
