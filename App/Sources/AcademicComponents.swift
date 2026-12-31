import Observation
import SwiftUI
import WikiContract
import WikiCore

@MainActor
@Observable
final class LocalAction {
    private(set) var running = false
    var failed = false

    func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !running else { return }
        running = true
        Task {
            defer { running = false }
            do { try await operation() } catch { failed = true }
        }
    }
}

extension View {
    @MainActor
    func localAction(_ action: LocalAction) -> some View {
        @Bindable var state = action
        return disabled(action.running)
            .alert("操作未完成", isPresented: $state.failed) {
                Button("好", role: .cancel) {}
            } message: {
                Text("本机数据没有更改。请检查存储空间，或在“个人”中查看本机数据状态后重试。")
            }
    }
}

extension TeachingWeek {
    var title: String {
        switch self {
        case .unconfirmed: "教学周待确认"
        case .beforeTerm: "学期尚未开始"
        case .outOfRange: "当前日期超出学期范围"
        case .week(let week): "第 \(week) 教学周"
        }
    }
}

extension LocalCourse {
    static let dayNames = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"]

    var dayTitle: String { Self.dayNames[day - 1] }
    var sourceTitle: String {
        switch source {
        case .manual: "手动添加"
        case .imported: "课表导入"
        case .schoolSynced: "教务同步"
        }
    }
    var sectionsText: String {
        guard hasValidSections else { return sectionsRaw.isEmpty ? "节次待确认" : sectionsRaw }
        return startSection == endSection ? "第 \(startSection) 节" : "第 \(startSection)–\(endSection) 节"
    }

    var color: Color { Self.tint(colorToken) }

    static func tint(_ token: String) -> Color {
        switch token {
        case "indigo": .indigo
        case "teal": .teal
        case "orange": .orange
        case "pink": .pink
        case "purple": .purple
        default: .blue
        }
    }

    static func colorName(_ token: String) -> String {
        switch token {
        case "indigo": "靛蓝"
        case "teal": "青绿"
        case "orange": "橙色"
        case "pink": "粉色"
        case "purple": "紫色"
        default: "蓝色"
        }
    }
}

// MARK: - Sheets

enum ScheduleRoute: Identifiable {
    case terms, create, detail(LocalCourse), slot(ScheduleSlot), pending([LocalCourse]), edit(LocalCourse)
    case importSchedule, exportSchedule, login

    var id: String {
        switch self {
        case .terms: "terms"
        case .create: "create"
        case .detail(let course): "detail.\(course.id)"
        case .slot(let slot): "slot.\(slot.id)"
        case .pending: "pending"
        case .edit(let course): "edit.\(course.id)"
        case .importSchedule: "import"
        case .exportSchedule: "export"
        case .login: "login"
        }
    }
}

extension View {
    @MainActor
    func scheduleSheets(_ route: Binding<ScheduleRoute?>, store: AppStore, campus: Campus) -> some View {
        sheet(item: route) { destination in
            switch destination {
            case .terms:
                TermSettingsSheet(store: store)
            case .create:
                CourseEditorSheet(store: store, campus: campus)
            case .detail(let course):
                CourseDetailSheet(store: store, campus: campus, course: course)
            case .slot(let slot):
                CourseListSheet(store: store, campus: campus, content: .slot(slot))
            case .pending(let courses):
                CourseListSheet(store: store, campus: campus, content: .pending(courses))
            case .edit(let course):
                CourseEditorSheet(store: store, campus: campus, course: course)
            case .importSchedule:
                ScheduleImportExportSheet(store: store, campus: campus, mode: .importSchedule)
            case .exportSchedule:
                ScheduleImportExportSheet(store: store, campus: campus, mode: .exportSchedule)
            case .login:
                SchoolLoginSheet(store: store, campus: campus)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !store.undoImportedIDs.isEmpty {
                UndoImportBanner(store: store)
            }
        }
    }
}

/// Every sync button behaves the same. Signed out, it opens the login sheet, which syncs the
/// timetable as soon as the school accepts the login.
@MainActor
func syncSchedule(_ store: AppStore, campus: Campus, route: Binding<ScheduleRoute?>) {
    if store.school.scope == nil {
        route.wrappedValue = .login
    } else {
        Task { await store.refreshSchoolTimetable(termId: store.termId, campus: campus) }
    }
}

private struct UndoImportBanner: View {
    let store: AppStore
    @State private var action = LocalAction()
    @Environment(\.pageMargin) private var margin

    var body: some View {
        HStack(spacing: 0) {
            Button {
                action.perform { try await store.undoImport() }
            } label: {
                Label("撤销本次导入", systemImage: "arrow.uturn.backward")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: Metrics.target, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("schedule.undo")
            Button { store.dismissUndo() } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: Metrics.target, height: Metrics.target)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("关闭撤销提示")
        }
        .chromeText()
        .padding(.leading, 16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, margin)
        .padding(.bottom, 8)
        .localAction(action)
    }
}

// MARK: - Lessons

/// What one timetable line needs, for a dated lesson or for a course shown without a week.
struct LessonLine: Identifiable {
    let course: LocalCourse
    var clock: String?
    var status = ScheduledLesson.Status.untimed
    var clashing = 1
    var id: UUID { course.id }

    init(course: LocalCourse, clock: String?) {
        self.course = course
        self.clock = clock
    }

    init(_ lesson: ScheduledLesson) {
        course = lesson.course
        clock = lesson.clockRange
        status = lesson.status
        clashing = lesson.columnCount
    }
}

/// One line of the timetable: clock, course colour, then what and where. The lesson in progress or
/// up next grows in place, so the day is never listed twice.
struct LessonRow: View {
    let line: LessonLine
    var highlighted = false
    var showWeeks = false
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .subheadline) private var clockWidth: CGFloat = 46

    private var course: LocalCourse { line.course }
    private var finished: Bool { line.status == .finished }

    private var progress: String? {
        guard highlighted else { return nil }
        switch line.status {
        case .inProgress(let minutes): return "正在上课 · 还剩 \(durationText(minutes: minutes))"
        case .upcoming(let minutes): return "下一节课 · \(durationText(minutes: minutes))后"
        case .finished, .untimed: return nil
        }
    }

    private var facts: [String] {
        let sections = line.clock == nil && !size.isAccessibilitySize ? "" : course.sectionsText
        return [course.location, course.teacher, sections].filter { !$0.isEmpty }
    }

    var body: some View {
        Group {
            if size.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 5) {
                    if let clock = line.clock {
                        Text(clock).font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    details
                }
                .courseMark(course.color)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    clock.frame(width: clockWidth, alignment: .leading)
                    details.courseMark(course.color)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var clock: some View {
        let ends = line.clock?.split(separator: "–").map(String.init) ?? []
        let sections = course.startSection == course.endSection
            ? "\(course.startSection)" : "\(course.startSection)–\(course.endSection)"
        return VStack(alignment: .leading, spacing: 3) {
            Text(ends.count == 2 ? ends[0] : sections)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(finished ? Color.secondary : Color.primary)
            Text(ends.count == 2 ? ends[1] : "节")
                .font(.footnote)
                .foregroundStyle(Color.secondary)
        }
        .monospacedDigit()
        .lineLimit(1)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let progress {
                Text(progress)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color.accentColor)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(course.name)
                    .font(highlighted ? .title3.weight(.semibold) : .body.weight(.medium))
                    .foregroundStyle(finished ? Color.secondary : Color.primary)
                if course.source == .schoolSynced { SchoolCourseMark() }
                if finished {
                    Spacer(minLength: 8)
                    Text("已结束").font(.footnote).foregroundStyle(Color.secondary)
                }
            }
            if size.isAccessibilitySize {
                ForEach(facts, id: \.self) { fact in secondary(fact) }
            } else if !facts.isEmpty {
                secondary(facts.joined(separator: " · "))
            }
            if showWeeks, !course.weeksRaw.isEmpty {
                Text(course.weeksRaw).font(.footnote).foregroundStyle(Color.secondary)
            }
            if line.clashing > 1 {
                Notice("时间冲突 · \(line.clashing) 门", font: .footnote.weight(.medium))
            }
        }
    }

    private func secondary(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Color.secondary)
    }
}

private extension View {
    /// The bar takes the height of the text beside it.
    func courseMark(_ color: Color) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 14)
            .overlay(alignment: .leading) { Capsule().fill(color).frame(width: 4) }
    }
}

struct SchoolCourseMark: View {
    var body: some View {
        Image(systemName: "building.columns")
            .font(.caption2)
            .foregroundStyle(Color.secondary)
            .accessibilityLabel("教务同步")
    }
}

// MARK: - Cards shared by 首页 and 课表

struct TermNotice: View {
    let week: TeachingWeek
    let open: @MainActor () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: Metrics.badgeGap) {
                IconBadge(symbol: "calendar.badge.exclamationmark", tint: .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(week == .beforeTerm ? "学期尚未开始" : "当前教学周待确认")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.primary)
                    Text(week == .outOfRange ? "日期超出学期范围，点此设置本周" : "点此设置本周")
                        .font(.subheadline)
                        .foregroundStyle(Color.accentColor)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                RowChevron()
            }
            .cardRow()
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("schedule.confirmWeek")
    }
}

struct EmptySchedule: View {
    let store: AppStore
    let campus: Campus
    @Binding var route: ScheduleRoute?
    @State private var action = LocalAction()
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let pair = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("本学期还没有课程").font(.headline)
                Text("登录教务系统即可同步，也可以手动新建或从 JSON 文件导入。课表只保存在本机。")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
            Button { syncSchedule(store, campus: campus, route: $route) } label: {
                Text("同步教务课表").wideButtonLabel()
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.school.busy)
            .accessibilityIdentifier("schedule.empty.sync")
            pair {
                Button { route = .create } label: { Text("新建课程").wideButtonLabel() }
                    .accessibilityIdentifier("schedule.empty.add")
                Button { route = .importSchedule } label: { Text("导入课表").wideButtonLabel() }
            }
            .buttonStyle(.bordered)
            Button {
                action.perform { try await store.loadExampleSchedule(campus: campus) }
            } label: {
                Text("加载示例课表").font(.subheadline).wideButtonLabel()
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("schedule.examples")
        }
        .cardRow(vertical: 18)
        .card()
        .localAction(action)
    }
}

struct ExampleScheduleNotice: View {
    let store: AppStore
    @State private var action = LocalAction()
    @Environment(\.pageMargin) private var margin

    var body: some View {
        HStack(spacing: 8) {
            Text("以上为虚构的示例课程")
                .foregroundStyle(Color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                action.perform { try await store.removeExampleSchedule() }
            } label: {
                Text("移除示例").frame(minHeight: Metrics.target).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("schedule.removeExamples")
        }
        .font(.footnote)
        .padding(.horizontal, margin)
        .localAction(action)
    }
}

struct PendingCourseText: View {
    let course: LocalCourse
    static let advice = "手动课程可补全时间，教务课程请到学校系统核对后重新同步。"

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(course.name).font(.body.weight(.medium)).foregroundStyle(Color.primary)
            Text([course.dayTitle, course.sectionsText, course.weeksRaw.isEmpty ? "周次待确认" : course.weeksRaw]
                .joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PendingCourses: View {
    let courses: [LocalCourse]
    @Binding var route: ScheduleRoute?
    @Environment(\.pageMargin) private var margin

    var body: some View {
        if !courses.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle("时间待确认")
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("schedule.pending")
                CardRows(courses) { course in
                    Button { route = course.source == .schoolSynced ? .detail(course) : .edit(course) } label: {
                        HStack(spacing: Metrics.badgeGap) {
                            PendingCourseText(course: course)
                            Text(course.source == .schoolSynced ? "查看" : "补全")
                                .font(.subheadline)
                                .foregroundStyle(Color.accentColor)
                        }
                        .cardRow()
                    }
                    .buttonStyle(.plain)
                }
                .card()
                Text(PendingCourseText.advice)
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, margin)
                    .padding(.top, 8)
            }
        }
    }
}
