import SwiftUI
import WikiContract
import WikiCore

/// 首页 answers "what is next today", then opens the study and campus tools.
struct HomeView: View {
    let store: AppStore
    let campus: Campus
    /// Switches to 课表 at the current week.
    let openSchedule: @MainActor () -> Void
    @State private var path: [HomeRoute] = []
    @State private var sheet: ScheduleRoute?
    @State private var loginForGrades = false
    @Environment(\.pageMargin) private var margin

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
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header(agenda.teachingWeek)
                    timetable(agenda)
                    SectionTitle("学习").padding(.top, 8).accessibilityAddTraits(.isHeader)
                    HomeToolCard(tools: HomeTool.study, tint: .indigo, open: open)
                    SectionTitle("生活").padding(.top, 8).accessibilityAddTraits(.isHeader)
                    HomeToolCard(tools: HomeTool.life, tint: .teal, open: open)
                    footer
                }
                .padding(.horizontal, margin)
                .padding(.bottom, 20)
            }
            .browsingText()
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("首页")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: HomeRoute.self) { route in
                HomeDestination(route: route, store: store, campus: campus)
            }
            .scheduleSheets($sheet, store: store, campus: campus)
            .sheet(isPresented: $loginForGrades) {
                // Login is a detour. A successful one continues to the page that asked for it.
                if store.school.scope != nil { path.append(.grades) }
            } content: {
                SchoolLoginSheet(store: store, campus: campus)
            }
        }
    }

    private func open(_ route: HomeRoute) {
        if route == .grades, store.school.scope == nil {
            loginForGrades = true
        } else {
            path.append(route)
        }
    }

    private func header(_ week: TeachingWeek) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(dateTitle)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("today.date")
            HStack(spacing: 6) {
                Button { sheet = .terms } label: {
                    HStack(spacing: 4) {
                        Text(week.title).fontWeight(.medium)
                        Image(systemName: "chevron.down").font(.caption2.bold())
                    }
                    .frame(minHeight: Metrics.target)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(week.title))
                .accessibilityHint("切换学期或设置第一周")
                .accessibilityIdentifier("today.week")
                .disabled(store.local.problems[.terms] != nil)
                Text("·").foregroundStyle(Color.secondary).accessibilityHidden(true)
                Text(campus.title)
                    .foregroundStyle(Color.secondary)
                    .accessibilityIdentifier("today.campus")
            }
            .font(.subheadline)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func timetable(_ agenda: TodayAgenda) -> some View {
        Button(action: openSchedule) {
            SectionTitle("今日课表") {
                HStack(spacing: 4) {
                    Text("完整课表")
                    RowChevron()
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("今日课表")
        .accessibilityHint("在课表中查看本周")
        .accessibilityIdentifier("today.schedule")
        VStack(alignment: .leading, spacing: Metrics.cardSpacing) {
            if store.local.problems[.courses] != nil || store.local.problems[.terms] != nil {
                Notice("本机课表暂时无法读取。请在“个人”中查看数据状态。").cardRow().card()
            } else {
                if agenda.teachingWeek.number == nil {
                    TermNotice(week: agenda.teachingWeek) { sheet = .terms }
                }
                if store.courses.isEmpty {
                    EmptySchedule(store: store, campus: campus, route: $sheet)
                } else {
                    today(agenda)
                    if store.hasExamples { ExampleScheduleNotice(store: store) }
                }
            }
        }
    }

    /// Courses without a confirmed time share one row here, because a synced timetable can hold
    /// several of them all term. 课表 lists each one.
    @ViewBuilder private func today(_ agenda: TodayAgenda) -> some View {
        let pending = agenda.unconfirmedCourses
        let dated = agenda.teachingWeek.number != nil
        if dated || !pending.isEmpty {
            VStack(spacing: 0) {
                if dated { lessons(agenda) }
                if dated && !pending.isEmpty { RowDivider() }
                if !pending.isEmpty { pendingRow(pending) }
            }
            .card()
        }
    }

    private func pendingRow(_ courses: [LocalCourse]) -> some View {
        Button { sheet = courses.count == 1 ? .detail(courses[0]) : .pending(courses) } label: {
            HStack(spacing: Metrics.badgeGap) {
                Notice(courses.count == 1 ? "\(courses[0].name) · 时间待确认" : "\(courses.count) 门课程时间待确认",
                       symbol: "calendar.badge.exclamationmark")
                RowChevron()
            }
            .cardRow()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("today.pending")
    }

    @ViewBuilder private func lessons(_ agenda: TodayAgenda) -> some View {
        if agenda.lessons.isEmpty {
            Text(agenda.unconfirmedCourses.isEmpty ? "今天没有课程" : "今天暂无已确认的课程")
                .font(.body)
                .foregroundStyle(Color.secondary)
                .cardRow(vertical: 16)
        } else {
            let focus = agenda.nextOrCurrentLesson?.id
            CardRows(agenda.lessons) { lesson in
                Button { sheet = .detail(lesson.course) } label: {
                    LessonRow(line: LessonLine(lesson), highlighted: lesson.id == focus)
                        .cardRow(vertical: lesson.id == focus ? 14 : 12,
                                 fill: lesson.id == focus ? Wash(tint: lesson.course.color, light: 0.08, dark: 0.16) : nil)
                }
                .buttonStyle(.plain)
                .accessibilityHint("查看课程详情")
                .accessibilityIdentifier(lesson.id == focus ? "today.highlight"
                                                            : "today.course.\(lesson.course.startSection)")
            }
        }
    }

    /// One line where it fits, so it stays clear of the tab bar.
    private var footer: some View {
        let offline = Text("课表离线可用").accessibilityIdentifier("today.offline")
        let disclaimer = Text("学生维护，非学校官方应用").accessibilityIdentifier("today.disclaimer")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                offline
                Text("·").accessibilityHidden(true)
                disclaimer
            }
            VStack(spacing: 2) {
                offline
                disclaimer
            }
        }
        .font(.footnote)
        .foregroundStyle(Color.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 24)
    }
}

// MARK: - Tools

enum HomeRoute: String, Hashable {
    case gpa, grades, curricula, contests, times
    case food, places, delivery, accommodation, navigation
}

/// Only tools that work on iOS appear here. 学习 keeps Android's names and order. 生活 holds the
/// campus life pages iOS has, because Android's own entries there need modules iOS does not have yet.
private struct HomeTool: Identifiable {
    let route: HomeRoute
    let title, symbol: String
    var id: HomeRoute { route }

    static let study = [
        HomeTool(route: .gpa, title: "绩点计算", symbol: "chart.bar.fill"),
        HomeTool(route: .grades, title: "成绩查询", symbol: "list.clipboard.fill"),
        HomeTool(route: .curricula, title: "培养方案", symbol: "doc.text.fill"),
        HomeTool(route: .contests, title: "竞赛查询", symbol: "trophy.fill"),
        HomeTool(route: .times, title: "上课时间", symbol: "clock.fill")
    ]
    static let life = [
        HomeTool(route: .food, title: "食堂美食", symbol: "fork.knife"),
        HomeTool(route: .delivery, title: "快递外卖", symbol: "shippingbox.fill"),
        HomeTool(route: .places, title: "校区地点", symbol: "map.fill"),
        HomeTool(route: .accommodation, title: "住宿生活", symbol: "bed.double.fill"),
        HomeTool(route: .navigation, title: "武科大导航", symbol: "globe")
    ]
}

/// Five equal columns in both cards, so the icons of 学习 and 生活 form straight lines.
/// Accessibility sizes use full-width rows instead of shrinking the captions.
private struct HomeToolCard: View {
    let tools: [HomeTool]
    let tint: Color
    let open: @MainActor (HomeRoute) -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if size.isAccessibilitySize {
            CardRows(tools) { tool in
                Button { open(tool.route) } label: {
                    HStack(spacing: Metrics.badgeGap) {
                        IconBadge(symbol: tool.symbol, tint: tint)
                        Text(tool.title).font(.body.weight(.medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        RowChevron()
                    }
                    .cardRow()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.\(tool.route.rawValue)")
            }
            .card()
        } else {
            HStack(alignment: .top, spacing: 0) {
                ForEach(tools) { tool in
                    Button { open(tool.route) } label: {
                        VStack(spacing: 7) {
                            IconBadge(symbol: tool.symbol, tint: tint, side: 44)
                            Text(tool.title)
                                .font(.caption)
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(tool.title))
                    .accessibilityShowsLargeContentViewer {
                        Label(tool.title, systemImage: tool.symbol)
                    }
                    .accessibilityIdentifier("home.\(tool.route.rawValue)")
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .padding(.horizontal, 8)
            .padding(.vertical, 14)
            .card()
        }
    }
}

private struct HomeDestination: View {
    let route: HomeRoute
    let store: AppStore
    let campus: Campus

    var body: some View {
        switch route {
        case .gpa: GPACalculatorView(store: store)
        case .grades: GPACalculatorView(store: store, source: .school)
        case .times: ClassTimesView(store: store, campus: campus)
        default:
            if let catalog = store.catalog { page(catalog) } else { CatalogUnavailableView() }
        }
    }

    @ViewBuilder private func page(_ catalog: CampusCatalog) -> some View {
        switch route {
        case .curricula: CurriculaDirectoryView(store: store, catalog: catalog)
        case .contests: ContestsDirectoryView(catalog: catalog)
        case .food: FoodDirectoryView(store: store, catalog: catalog)
        case .places: PlacesView(catalog: catalog)
        case .navigation: NavigationDirectoryView(store: store, catalog: catalog)
        case .delivery: guide("/life/delivery", in: catalog)
        case .accommodation: guide("/campus/accommodation", in: catalog)
        case .gpa, .grades, .times: EmptyView()
        }
    }

    @ViewBuilder private func guide(_ path: String, in catalog: CampusCatalog) -> some View {
        if let guide = catalog.guide(path) { GuideReaderView(guide: guide) } else { CatalogUnavailableView() }
    }
}
