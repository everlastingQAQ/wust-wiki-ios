import SchoolSession
import SwiftUI
import WikiContract
import WikiCore

/// 首页: 今日课表, then the tools of 学习 and 生活, in the order chosen in 编辑首页.
struct HomeView: View {
    let store: AppStore
    let campus: Campus
    /// Switches to 课表 at the current week.
    let openSchedule: @MainActor () -> Void
    @State private var path: [HomeRoute] = []
    @State private var sheet: ScheduleRoute?
    @State private var loginForGrades = false
    /// The account that login produced. Another one never opens this page.
    @State private var gradeScope: SchoolAccountScope?
    @State private var editing = false
    @AppStorage("homeLayout") private var savedLayout = HomeLayout()
    /// UI tests always start from the default order.
    @State private var testLayout = HomeLayout()
    @Environment(\.pageMargin) private var margin

    private var layout: Binding<HomeLayout> { store.isUITest ? $testLayout : $savedLayout }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    let sections = layout.wrappedValue.visible
                    ForEach(sections) { section in
                        content(section, first: section == sections.first)
                    }
                    if sections.contains(.timetable), let text = exampleText {
                        ExampleScheduleNotice(store: store, text: text).padding(.top, 14)
                    }
                }
                .padding(.horizontal, margin)
                .padding(.bottom, 20)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                HomeHeader(now: store.now) { editing = true }
            }
            .browsingText()
            .background(Palette.canvas)
            .navigationTitle("首页")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBar(.hidden)
            .navigationDestination(for: HomeRoute.self) { route in
                HomeDestination(route: route, store: store, campus: campus).navigationBar(.visible)
            }
            .scheduleSheets($sheet, store: store, campus: campus)
            .sheet(isPresented: $loginForGrades) {
                // Login is a detour. A successful one continues to the page that asked for it.
                let scope = gradeScope
                gradeScope = nil
                if let scope, store.school.scope == scope { path.append(.grades) }
            } content: {
                SchoolLoginSheet(store: store, campus: campus) { gradeScope = $0 }
            }
            .sheet(isPresented: $editing) { HomeEditorSheet(layout: layout) }
        }
    }

    /// Only about the lessons on this page, and only as many as are fictional.
    private var exampleText: String? {
        let today = store.agenda(campus: campus).lessons.map(\.course)
        let count = today.filter(store.isExample).count
        guard count > 0 else { return nil }
        return count == today.count ? "今日课表为虚构的示例课程" : "今日课表含 \(count) 门虚构的示例课程"
    }

    @ViewBuilder private func content(_ section: HomeSection, first: Bool) -> some View {
        switch section {
        case .timetable:
            DayCard(store: store, campus: campus, showsClock: layout.wrappedValue.showsClock,
                    sheet: $sheet, openSchedule: openSchedule)
                .padding(.top, first ? 0 : 28)
        case .exams:
            EmptyView()
        case .study:
            SectionTitle(section.title, top: first ? 0 : 28)
            HomeTiles(tools: HomeTool.study, open: open)
        case .life:
            SectionTitle(section.title, top: first ? 0 : 28)
            HomeTiles(tools: HomeTool.life, open: open)
        }
    }

    private func open(_ route: HomeRoute) {
        if route == .grades, store.school.scope == nil {
            gradeScope = nil
            loginForGrades = true
        } else {
            path.append(route)
        }
    }
}

// MARK: - Header

/// The brand and the date share one baseline. A narrow phone or large text puts the date below.
private struct HomeHeader: View {
    let now: Date
    let edit: @MainActor () -> Void
    @Environment(\.pageMargin) private var margin

    private var date: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = CampusCalendar.calendar
        formatter.timeZone = CampusCalendar.calendar.timeZone
        formatter.dateFormat = "M月d日 EEEE"
        return formatter.string(from: now)
    }

    var body: some View {
        HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) { texts }
                VStack(alignment: .leading, spacing: 0) { texts }
            }
            Spacer(minLength: 0)
            Button(action: edit) {
                Image(systemName: "pencil")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .frame(width: Metrics.target, height: Metrics.target)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .controlSurface(Circle(), fallback: Palette.card)
            .accessibilityLabel("编辑首页")
            .accessibilityShowsLargeContentViewer { Label("编辑首页", systemImage: "pencil") }
            .accessibilityIdentifier("home.edit")
        }
        .frame(minHeight: Metrics.target)
        .padding(.horizontal, margin)
        .padding(.bottom, 12)
        .background(Palette.canvas)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    @ViewBuilder private var texts: some View {
        Text("武科大 Wiki").pageTitle().lineLimit(1).minimumScaleFactor(0.7)
        Text(date)
            .font(.headline.monospacedDigit())
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
            .accessibilityIdentifier("today.date")
    }
}

// MARK: - Tools

enum HomeRoute: String, Hashable {
    case gpa, grades, curricula, contests, times
    case food, places, delivery, accommodation
}

/// Android's names and order. A tool without an iOS page opens its web page and shows ↗.
struct HomeTool: Identifiable {
    enum Target {
        case page(HomeRoute)
        case web(URL)
    }

    let id, title: String
    let icon: EntryIcon
    let target: Target

    private init(_ route: HomeRoute, _ title: String, _ icon: EntryIcon) {
        id = route.rawValue
        self.title = title
        self.icon = icon
        target = .page(route)
    }

    private init(_ id: String, _ title: String, _ icon: EntryIcon, _ url: URL) {
        self.id = id
        self.title = title
        self.icon = icon
        target = .web(url)
    }

    static let study = [
        HomeTool(.gpa, "绩点计算", .gpa),
        HomeTool(.grades, "成绩查询", .grades),
        HomeTool("average", "平均分", .average, WebPage.average),
        HomeTool(.curricula, "培养方案", .curricula),
        HomeTool(.contests, "竞赛查询", .contests),
        HomeTool(.times, "上课时间", .times),
        HomeTool("secondClass", "第二课堂", .secondClass, WebPage.secondClass),
        HomeTool("library", "图书馆", .library, WebPage.library)
    ]
    /// The first two are Android's. The other four are iOS pages, which Android keeps in 校园.
    static let life = [
        HomeTool("dorm", "查宿舍", .dorm, WebPage.dorm),
        HomeTool("shuttle", "校车", .shuttle, WebPage.shuttle),
        HomeTool(.food, "食堂美食", .food),
        HomeTool(.delivery, "快递外卖", .delivery),
        HomeTool(.places, "校区地点", .places),
        HomeTool(.accommodation, "住宿生活", .accommodation)
    ]
}

/// Two columns of equal tiles, 10 points apart both ways. Accessibility sizes use one column.
private struct HomeTiles: View {
    let tools: [HomeTool]
    let open: @MainActor (HomeRoute) -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if size.isAccessibilitySize {
            VStack(spacing: 10) {
                ForEach(tools) { tile($0) }
            }
        } else {
            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                ForEach(Array(stride(from: 0, to: tools.count, by: 2)), id: \.self) { index in
                    GridRow {
                        ForEach(tools[index..<min(index + 2, tools.count)]) { tile($0) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func tile(_ tool: HomeTool) -> some View {
        switch tool.target {
        case .page(let route):
            Button { open(route) } label: { HomeTileLabel(tool: tool, web: false) }
                .buttonStyle(TileButtonStyle())
                .accessibilityIdentifier("home.\(tool.id)")
        case .web(let url):
            Link(destination: url) { HomeTileLabel(tool: tool, web: true) }
                .buttonStyle(TileButtonStyle())
                .accessibilityHint(WebPage.hint)
                .accessibilityIdentifier("home.\(tool.id)")
        }
    }
}

private struct HomeTileLabel: View {
    let tool: HomeTool
    let web: Bool

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(symbol: tool.icon.symbol, hue: tool.icon.hue, size: .tile)
            Text(tool.title)
                .font(.headline)
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            if web { RowArrow(kind: .web) }
        }
        .padding(.leading, 11)
        .padding(.trailing, 16)
        .frame(maxWidth: .infinity, minHeight: 56)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Palette.fill : Color.clear)
            .tile()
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
        case .delivery: guide("/life/delivery", in: catalog)
        case .accommodation: guide("/campus/accommodation", in: catalog)
        case .gpa, .grades, .times: EmptyView()
        }
    }

    @ViewBuilder private func guide(_ path: String, in catalog: CampusCatalog) -> some View {
        if let guide = catalog.guide(path) { GuideReaderView(guide: guide) } else { CatalogUnavailableView() }
    }
}
