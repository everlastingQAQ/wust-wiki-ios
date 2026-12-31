import SchoolSession
import SwiftUI
import WikiContract
import WikiCore

struct ScheduleView: View {
    let store: AppStore
    @Binding var campus: Campus
    /// Owned by the tab container. Opening this tab keeps the week last shown, while the card on 首页
    /// returns to the current week.
    @Binding var previewWeek: Int?
    @State private var mode = Mode.grid
    @State private var route: ScheduleRoute?
    @State private var showsAll = false
    @State private var strip = false
    @State private var pickedPlace = 0
    @State private var bottomInset: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayScale) private var scale
    @Environment(\.pageMargin) private var margin
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Mode: Hashable { case grid, list }

    private var currentWeek: Int? { store.teachingWeek.number }
    /// `nil` shows all courses, while the current week is unconfirmed or after 全部课程 in the menu.
    private var week: Int? { showsAll ? nil : previewWeek ?? currentWeek }
    private var blocked: Bool { store.local.problems[.courses] != nil || store.local.problems[.terms] != nil }
    private var showsGrid: Bool {
        week != nil && mode == .grid && !typeSize.isAccessibilitySize && !store.courses.isEmpty && !blocked
    }

    private func monday(of week: Int) -> Date? {
        guard let currentWeek else { return nil }
        return CampusCalendar.calendar.date(byAdding: .day, value: (week - currentWeek) * 7,
                                            to: CampusCalendar.monday(containing: store.now))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if strip, !blocked {
                WeekStrip(courses: store.courses, week: week, currentWeek: currentWeek) { show($0) }
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            GeometryReader { proxy in
                ScrollView { content(in: proxy.size) }
            }
        }
        .browsingText()
        .background(Palette.paper)
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
        .navigationTitle("课表")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBar(.hidden)
        .sensoryFeedback(.selection, trigger: week)
        .sensoryFeedback(.impact, trigger: pickedPlace)
        .scheduleSheets($route, store: store, campus: campus)
        .onChange(of: store.termId) { reset() }
        .onChange(of: store.teachingWeek) { old, _ in
            if old.number == nil || previewWeek == old.number { reset() }
        }
    }

    private func reset() {
        previewWeek = nil
        showsAll = false
    }

    private func show(_ next: Int) {
        guard LocalCourse.teachingWeeks.contains(next) else { return }
        showsAll = false
        previewWeek = next == currentWeek ? nil : next
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                titleRow(back: "回到本周")
                titleRow(back: "本周")
                titleRow(back: nil)
            }
            .frame(minHeight: Metrics.target)
            Button { route = .terms } label: {
                Text("\(termFacts(store.termId)) · \(campus.title)作息")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Palette.ink2)
                    .multilineTextAlignment(.leading)
                    .padding(.leading, -0.67)
                    .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                    .contentShape(Rectangle().inset(by: -6))
            }
            .buttonStyle(.plain)
            .disabled(blocked)
            .accessibilityHint("切换学期或设置第 1 周")
            .accessibilityIdentifier("schedule.term")
            if typeSize.isAccessibilitySize, week != nil {
                Text("辅助字号下显示列表视图")
                    .font(.footnote)
                    .foregroundStyle(Palette.ink2)
                    .accessibilityIdentifier("schedule.automaticList")
            }
        }
        .padding(.horizontal, margin)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// `back` names the button that returns to the current week. The shorter name is for narrow phones,
    /// and without room for either one the week strip leads back.
    private func titleRow(back: String?) -> some View {
        HStack(spacing: 8) {
            weekButton
            Spacer(minLength: 0)
            if let back, let currentWeek, week != currentWeek, !blocked {
                Button { show(currentWeek) } label: {
                    Text(back)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.tint)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 14)
                        .frame(height: Metrics.target)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .controlSurface(Capsule(), fallback: Palette.inset)
                .accessibilityLabel("回到本周")
                .accessibilityIdentifier("schedule.current")
            }
            buttons
        }
    }

    private var weekButton: some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy) { strip.toggle() }
        } label: {
            HStack(spacing: 8) {
                Text(week.map { "第 \($0) 周" } ?? "全部课程")
                    .monospacedDigit()
                    .pageTitle()
                    .contentTransition(.numericText())
                Image(systemName: "chevron.down")
                    .font(.headline)
                    .foregroundStyle(Palette.ink2)
                    .rotationEffect(.degrees(strip ? -180 : 0))
            }
            .lineLimit(1)
            .fixedSize()
            .frame(minHeight: Metrics.target)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(blocked)
        .accessibilityLabel(Text(week.map { "第 \($0) 周" } ?? "全部课程"))
        .accessibilityValue(Text(strip ? "已展开" : "已收起"))
        .accessibilityHint("选择教学周")
        .accessibilityIdentifier("schedule.week")
        .accessibilityAction(named: "上一周") { if let week { show(week - 1) } }
        .accessibilityAction(named: "下一周") { if let week { show(week + 1) } }
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            Button { route = .create } label: { symbol("plus", "新建课程") }
                .disabled(blocked)
                .accessibilityLabel("新建课程")
                .accessibilityIdentifier("schedule.add")
            Button { syncSchedule(store, campus: campus, route: $route) } label: {
                if store.school.busy {
                    ProgressView().frame(width: 46, height: Metrics.target)
                } else {
                    symbol("arrow.triangle.2.circlepath", "同步教务课表")
                }
            }
            .disabled(store.school.busy)
            .accessibilityLabel("同步教务课表")
            .accessibilityIdentifier("schedule.schoolSync")
            actions
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 2)
        .controlSurface(Capsule(), fallback: Palette.inset)
        .dynamicTypeSize(.large)
    }

    private func symbol(_ name: String, _ title: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .frame(width: 46, height: Metrics.target)
            .contentShape(Rectangle())
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: name) }
    }

    private var actions: some View {
        Menu {
            if !typeSize.isAccessibilitySize, week != nil {
                Picker("课表样式", selection: $mode) {
                    Label("周视图", systemImage: "calendar").tag(Mode.grid)
                    Label("列表视图", systemImage: "list.bullet").tag(Mode.list)
                }
                .pickerStyle(.inline)
                .accessibilityIdentifier("schedule.mode")
            }
            if currentWeek == nil, previewWeek != nil, !showsAll {
                Button { showsAll = true } label: { Label("显示全部课程", systemImage: "list.bullet.rectangle") }
            }
            Picker("作息", selection: $campus) {
                ForEach(Campus.allCases, id: \.self) { value in Text("\(value.title)校区作息").tag(value) }
            }
            .pickerStyle(.inline)
            Section {
                Button { route = .terms } label: { Label("学期与第 1 周", systemImage: "calendar.badge.clock") }
                    .disabled(blocked)
                Button { route = .importSchedule } label: { Label("导入课表", systemImage: "square.and.arrow.down") }
                    .disabled(blocked)
                Button { route = .exportSchedule } label: { Label("导出课表", systemImage: "square.and.arrow.up") }
                    .disabled(blocked || store.manualCourses.isEmpty)
            }
        } label: {
            symbol("ellipsis", "课表操作")
        }
        .accessibilityLabel("课表操作")
        .accessibilityIdentifier("schedule.more")
    }

    // MARK: - Content

    @ViewBuilder private func content(in space: CGSize) -> some View {
        let courses = store.courses
        VStack(alignment: .leading, spacing: 0) {
            if blocked {
                Notice("本机课表暂时无法读取。请在“个人”中查看数据状态。").cardRow().card(Palette.inset).padding(.top, 14)
            } else {
                notices
                if courses.isEmpty {
                    EmptySchedule(store: store, campus: campus, route: $route).padding(.top, 14)
                } else if showsGrid {
                    grid(in: space, courses: courses)
                } else {
                    list(courses)
                }
                if !courses.isEmpty { more(courses) }
            }
        }
        .padding(.horizontal, margin)
        .padding(.bottom, 20)
    }

    /// Above the timetable, so that nobody misses them. A week without notices keeps the whole page.
    @ViewBuilder private var notices: some View {
        if let message = store.school.failureMessage, store.school.state != .signedOut, !store.school.busy {
            Notice(message).cardRow().card(Palette.inset).padding(.top, 14)
        }
        if currentWeek == nil {
            TermNotice(week: store.teachingWeek) { route = .terms }.padding(.top, 14)
        }
    }

    private func list(_ courses: [LocalCourse]) -> some View {
        let times = store.times(campus)
        let days = ScheduleDay.week(week, monday: week.flatMap(monday(of:)), courses: courses, times: times)
        return DayListView(days: days, week: week, courses: courses, times: times, today: today(in: week), route: $route)
    }

    private func today(in week: Int?) -> Int? {
        guard let week, week == currentWeek else { return nil }
        return CampusCalendar.weekday(store.now)
    }

    /// The grid takes the height between the header and the tab bar. Everything after it waits below the
    /// tab bar, so that no title shows through the glass.
    @ViewBuilder private func grid(in space: CGSize, courses: [LocalCourse]) -> some View {
        // The strip already leaves 4 points below its chips.
        let top: CGFloat = strip ? 10 : 12
        let metrics = GridMetrics(space: CGSize(width: max(0, space.width - margin * 2), height: space.height - top),
                                  rows: GridMetrics.rows(for: courses), scale: scale)
        let times = store.times(campus)
        if let week {
            WeekPager(week: week, select: show) { number in
                WeekGridView(days: ScheduleDay.week(number, monday: monday(of: number), courses: courses, times: times),
                             times: times, metrics: metrics, today: today(in: number), open: open, add: add)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .padding(.horizontal, margin)
            }
            .frame(height: GridMetrics.heading + metrics.height)
            // On the pager, because the weeks beside the shown one stay loaded outside the screen.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("schedule.grid")
            .padding(.top, top)
            .padding(.horizontal, -margin)
        }
        Color.clear.frame(height: metrics.fits ? max(32, bottomInset + 32 / 3) : 32)
    }

    /// Below the timetable or the list: courses without a place, then what the grey and folded blocks mean.
    private func more(_ courses: [LocalCourse]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            PendingCourses(courses: courses.filter(\.needsConfirmation), route: $route)
            if showsGrid { legend(courses) }
            if store.hasExamples { ExampleScheduleNotice(store: store) }
        }
        .padding(.top, showsGrid ? 0 : 28)
    }

    private func open(_ slot: ScheduleSlot) {
        route = slot.courses.count == 1 ? .detail(slot.courses[0]) : .slot(slot)
    }

    private func add(_ day: Int, _ start: Int) {
        pickedPlace += 1
        route = .createAt(day: day, start: start)
    }

    @ViewBuilder private func legend(_ courses: [LocalCourse]) -> some View {
        let slots = week.map { number in
            ScheduleDay.week(number, monday: nil, courses: courses, times: store.times(campus)).flatMap(\.slots)
        } ?? []
        let parts = [slots.contains { $0.lessons.isEmpty } ? "灰色为其他周的课程" : nil,
                     slots.contains { $0.hasMore } ? "折角表示其他周还有课程" : nil].compactMap { $0 }
        if !parts.isEmpty {
            Text(parts.joined(separator: "，") + "。")
                .font(.footnote)
                .foregroundStyle(Palette.ink2)
                .padding(.horizontal, Metrics.inset)
        }
    }
}

/// One page for each teaching week. The grid follows the finger from week to week.
private struct WeekPager<Page: View>: View {
    let week: Int
    let select: @MainActor (Int) -> Void
    let content: @MainActor (Int) -> Page
    /// Starts at the right week, so that the first layout never passes through week 1.
    @State private var page: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(week: Int, select: @escaping @MainActor (Int) -> Void,
         @ViewBuilder content: @escaping @MainActor (Int) -> Page) {
        self.week = week
        self.select = select
        self.content = content
        _page = State(initialValue: week)
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 0) {
                ForEach(LocalCourse.teachingWeeks, id: \.self) { number in
                    content(number)
                        .containerRelativeFrame(.horizontal)
                        .accessibilityHidden(number != week)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $page)
        .scrollIndicators(.hidden)
        .onChange(of: week) { old, next in
            guard next != page else { return }
            // Only a neighbouring week slides in. A longer way would pass, and select, every week between.
            withAnimation(abs(old - next) == 1 && !reduceMotion ? .snappy : nil) { page = next }
        }
        .onChange(of: page) { _, next in
            if let next, next != week { select(next) }
        }
    }
}

struct DayListView: View {
    let days: [ScheduleDay]
    let week: Int?
    let courses: [LocalCourse]
    let times: [[String]]
    let today: Int?
    @Binding var route: ScheduleRoute?

    private func rows(_ day: ScheduleDay) -> [LessonLine] {
        guard week == nil else { return day.lessons.map { LessonLine($0) } }
        return courses.filter { $0.day == day.id && !$0.needsConfirmation }
            .sorted { $0.startSection < $1.startSection }
            .map { LessonLine(course: $0, clock: TodayAgendaEngine.clockRange(for: $0, campusTimes: times)) }
    }

    private func title(_ day: ScheduleDay, empty: Bool) -> String {
        let date = day.monthAndDay.map { " · \($0.month)月\($0.day)日" } ?? ""
        return day.title + date + (day.id == today ? " · 今天" : "") + (empty ? " · 无课" : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(days) { day in
                let rows = rows(day)
                SectionTitle(title(day, empty: rows.isEmpty), top: day.id == 1 ? 18 : 28)
                    .accessibilityIdentifier("schedule.day.\(day.id)")
                if !rows.isEmpty {
                    CardRows(rows) { line in
                        Button { route = .detail(line.course) } label: {
                            LessonRow(line: line, details: line.details).cardRow(minHeight: 60, vertical: 9)
                        }
                        .buttonStyle(RowButtonStyle())
                        .accessibilityHint("查看课程详情")
                        .accessibilityIdentifier("schedule.lesson.\(day.id).\(line.course.startSection)")
                    }
                    .card(Palette.inset)
                }
            }
        }
    }
}
