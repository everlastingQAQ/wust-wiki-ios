import SchoolSession
import SwiftUI
import WikiContract
import WikiCore

struct ScheduleView: View {
    let store: AppStore
    @Binding var campus: Campus
    /// Owned by the tab container. Opening this tab keeps the week last shown, while the link on 首页
    /// returns to the current week.
    @Binding var previewWeek: Int?
    @State private var mode = Mode.grid
    @State private var route: ScheduleRoute?
    @State private var forward = true
    @State private var swipe = SwipeClock()
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.pageMargin) private var margin
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The grid's height leaves this much room, so a week without notices never scrolls.
    private let bottom: CGFloat = 12

    private enum Mode: Hashable { case grid, list }

    /// A swipe may begin on a lesson. The time lets that lesson ignore the same touch, and a plain
    /// class avoids redrawing the grid while the finger moves.
    @MainActor
    private final class SwipeClock { var last = Date.distantPast }

    private var currentWeek: Int? { store.teachingWeek.number }
    private var week: Int? { previewWeek ?? currentWeek }
    private var blocked: Bool { store.local.problems[.courses] != nil || store.local.problems[.terms] != nil }
    private var monday: Date? {
        guard let week, let currentWeek else { return nil }
        return CampusCalendar.calendar.date(byAdding: .day, value: (week - currentWeek) * 7,
                                            to: CampusCalendar.monday(containing: store.now))
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if blocked {
                        Notice("本机课表暂时无法读取。请在“个人”中查看数据状态。").cardRow().card()
                            .padding(.top, 8)
                    } else {
                        controls
                        content(in: CGSize(width: max(0, proxy.size.width - margin * 2),
                                           height: proxy.size.height - Metrics.target - bottom))
                    }
                }
                .padding(.horizontal, margin)
                .padding(.bottom, bottom)
            }
        }
        .browsingText()
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("课表")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarItems }
        .scheduleSheets($route, store: store, campus: campus)
        .onChange(of: store.termId) { previewWeek = nil }
        .onChange(of: store.teachingWeek) { old, _ in
            if old.number == nil || previewWeek == old.number { previewWeek = nil }
        }
    }

    // MARK: - Header

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        if let currentWeek, week != currentWeek, !blocked {
            ToolbarItem(placement: .topBarLeading) {
                Button("本周") { show(currentWeek) }
                    .accessibilityLabel("回到本周")
                    .accessibilityIdentifier("schedule.current")
            }
        }
        ToolbarItem(placement: .principal) { weekMenu }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { route = .create } label: { Label("新建课程", systemImage: "plus") }
                .disabled(blocked)
                .accessibilityIdentifier("schedule.add")
            Button { syncSchedule(store, campus: campus, route: $route) } label: {
                if store.school.busy {
                    ProgressView()
                } else {
                    Label("同步教务课表", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .disabled(store.school.busy)
            .accessibilityIdentifier("schedule.schoolSync")
            actions
        }
    }

    private var weekMenu: some View {
        Menu {
            Picker("教学周", selection: Binding(get: { week }, set: { show($0) })) {
                if currentWeek == nil { Text("全部课程").tag(Int?.none) }
                ForEach(LocalCourse.teachingWeeks, id: \.self) { number in
                    Text(number == currentWeek ? "第 \(number) 周 · 本周" : "第 \(number) 周").tag(Int?.some(number))
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Text(week.map { "第 \($0) 周" } ?? "全部课程").font(.headline.monospacedDigit())
                Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(Color.secondary)
            }
            .foregroundStyle(Color.primary)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .padding(.horizontal, 8)
            .frame(minHeight: Metrics.target)
            .contentShape(Rectangle())
        }
        .disabled(blocked)
        .accessibilityLabel(Text(week.map { "第 \($0) 周" } ?? "全部课程"))
        .accessibilityHint("选择教学周")
        .accessibilityIdentifier("schedule.week")
    }

    private var actions: some View {
        Menu {
            if week != nil, !typeSize.isAccessibilitySize {
                Picker("课表样式", selection: $mode) {
                    Label("周视图", systemImage: "calendar").tag(Mode.grid)
                    Label("列表视图", systemImage: "list.bullet").tag(Mode.list)
                }
                .pickerStyle(.inline)
                .accessibilityIdentifier("schedule.mode")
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
            Label("课表操作", systemImage: menuSymbol)
        }
        .accessibilityIdentifier("schedule.more")
    }

    /// From iOS 26 the toolbar draws its own capsule around the symbol.
    private var menuSymbol: String {
        if #available(iOS 26, *) { return "ellipsis" }
        return "ellipsis.circle"
    }

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                step(-1, symbol: "chevron.left", title: "上一周", edge: .leading)
                Button { route = .terms } label: {
                    Text("\(termTitle(store.termId)) · \(campus.title)作息")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: Metrics.target)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("切换学期或设置第 1 周")
                .accessibilityIdentifier("schedule.term")
                step(1, symbol: "chevron.right", title: "下一周", edge: .trailing)
            }
            if typeSize.isAccessibilitySize {
                Text("辅助字号下显示列表视图")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("schedule.automaticList")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// The symbol sits on the card's edge and the touch area extends inwards.
    private func step(_ change: Int, symbol: String, title: LocalizedStringKey, edge: Alignment) -> some View {
        let next = week.map { $0 + change }
        return Button { if let next { show(next) } } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: Metrics.target, height: Metrics.target, alignment: edge)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(next.map { !LocalCourse.teachingWeeks.contains($0) } ?? true)
        .accessibilityLabel(title)
    }

    // MARK: - Content

    @ViewBuilder private func content(in space: CGSize) -> some View {
        let courses = store.courses
        VStack(alignment: .leading, spacing: Metrics.cardSpacing) {
            if let failure = store.school.failure, store.school.state != .signedOut, !store.school.busy {
                Notice(failure.schoolMessage).cardRow().card()
            }
            if currentWeek == nil { TermNotice(week: store.teachingWeek) { route = .terms } }
            if courses.isEmpty {
                EmptySchedule(store: store, campus: campus, route: $route)
            } else {
                let times = store.times(campus)
                let days = ScheduleDay.week(week, monday: monday, courses: courses, times: times)
                let today = week == currentWeek ? CampusCalendar.weekday(store.now) : nil
                if let week, mode == .grid, !typeSize.isAccessibilitySize {
                    grid(days, week: week, times: times, today: today, space: space)
                } else {
                    DayListView(days: days, week: week, courses: courses, times: times, today: today, route: $route)
                }
                PendingCourses(courses: courses.filter(\.needsConfirmation), route: $route)
                if store.hasExamples { ExampleScheduleNotice(store: store) }
            }
        }
    }

    @ViewBuilder private func grid(_ days: [ScheduleDay], week: Int, times: [[String]], today: Int?,
                                   space: CGSize) -> some View {
        let slots = days.flatMap(\.slots)
        let legend = [slots.contains { $0.lessons.isEmpty } ? "灰色为其他周的课程" : nil,
                      slots.contains { $0.hasMore } ? "折角表示其他周还有课程" : nil].compactMap { $0 }
        WeekGridView(days: days, times: times,
                     space: CGSize(width: space.width, height: space.height - (legend.isEmpty ? 0 : 30)),
                     today: today) { slot in
            guard Date().timeIntervalSince(swipe.last) > 0.4 else { return }
            if slot.courses.count == 1 {
                route = .detail(slot.courses[0])
            } else {
                route = .slot(slot)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .simultaneousGesture(weekSwipe)
        .id(week)
        .transition(.push(from: forward ? .trailing : .leading))
        if !legend.isEmpty {
            Text(legend.joined(separator: "，") + "。")
                .font(.footnote)
                .foregroundStyle(Color.secondary)
                .padding(.horizontal, margin)
        }
    }

    /// The long minimum distance lets vertical scrolling win.
    private var weekSwipe: some Gesture {
        DragGesture(minimumDistance: 30)
            .onChanged { value in
                if abs(value.translation.width) > abs(value.translation.height) { swipe.last = Date() }
            }
            .onEnded { value in
                let move = value.translation
                guard let week, abs(move.width) > 60, abs(move.width) > abs(move.height) * 2 else { return }
                show(move.width < 0 ? week + 1 : week - 1)
            }
    }

    /// `nil` shows all courses, which the menu offers while the current week is unconfirmed.
    private func show(_ next: Int?) {
        guard next != week, next.map({ LocalCourse.teachingWeeks.contains($0) }) ?? true else { return }
        forward = (next ?? 0) > (week ?? 0)
        // The outgoing grid must learn the new direction before it leaves.
        Task { @MainActor in
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
                previewWeek = next == currentWeek ? nil : next
            }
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
        guard week == nil else { return day.lessons.map(LessonLine.init) }
        return courses.filter { $0.day == day.id && !$0.needsConfirmation }
            .sorted { $0.startSection < $1.startSection }
            .map { LessonLine(course: $0, clock: TodayAgendaEngine.clockRange(for: $0, campusTimes: times)) }
    }

    private func title(_ day: ScheduleDay) -> String {
        let date = day.monthAndDay.map { " · \($0.month)月\($0.day)日" } ?? ""
        return day.title + date + (day.id == today ? " · 今天" : "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(days) { day in
                let rows = rows(day)
                SectionTitle(title(day)) {
                    if rows.isEmpty { Text("无课") }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("schedule.day.\(day.id)")
                if !rows.isEmpty {
                    CardRows(rows) { line in
                        Button { route = .detail(line.course) } label: {
                            LessonRow(line: line, showWeeks: true).cardRow()
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("schedule.lesson.\(day.id).\(line.course.startSection)")
                    }
                    .card()
                }
            }
        }
    }
}
