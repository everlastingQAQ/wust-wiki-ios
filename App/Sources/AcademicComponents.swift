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
    case terms, create, createAt(day: Int, start: Int), detail(LocalCourse), slot(ScheduleSlot), pending([LocalCourse]), edit(LocalCourse)
    case importSchedule, exportSchedule, login

    var id: String {
        switch self {
        case .terms: "terms"
        case .create: "create"
        case .createAt(let day, let start): "create.\(day).\(start)"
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
            case .createAt(let day, let start):
                CourseEditorSheet(store: store, campus: campus, day: day, start: start)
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
                    .foregroundStyle(Palette.ink2)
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

/// What stands at the end of a lesson: the time left, or the wait until it starts.
struct LessonNote: Equatable {
    let text: String
    var live = false

    /// `next` marks the first lesson that has not started. Later ones show no countdown.
    init?(_ status: ScheduledLesson.Status, next: Bool) {
        switch status {
        case .inProgress(let minutes):
            text = "还剩 \(durationText(minutes: minutes))"
            live = true
        case .upcoming(let minutes) where next:
            // A long wait takes two lines, so the course name keeps its room.
            text = durationText(minutes: minutes) + (minutes > 60 && minutes % 60 != 0 ? "\n" : "") + "后开始"
        default:
            return nil
        }
    }
}

/// One lesson: a bar in the course colour, start and end, then what and where.
struct LessonRow: View {
    let line: LessonLine
    var note: LessonNote?
    /// Further lines under the room, used by lists that have space for them.
    var details: [String] = []
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .headline) private var clockWidth: CGFloat = 62

    private var course: LocalCourse { line.course }
    private var ends: [String] { line.clock?.split(separator: "–").map(String.init) ?? [] }

    private var name: String {
        if case .inProgress = line.status { return "上课中 · \(course.name)" }
        return course.name
    }

    private var place: String {
        [course.sectionsText, course.location].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        Group {
            if size.isAccessibilitySize { stacked } else { columns }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(line.status == .finished ? "已结束" : ""))
    }

    private var columns: some View {
        HStack(spacing: 0) {
            Capsule()
                .fill(Palette.mark(course.colorToken))
                .frame(width: 4, height: 38)
                .padding(.trailing, 12)
            clock.frame(width: clockWidth, alignment: .leading)
            text
            if let note {
                noteText(note).multilineTextAlignment(.trailing).padding(.leading, 8)
            }
        }
    }

    /// Large text puts every fact on its own line, and the note under the room.
    private var stacked: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let clock = line.clock { Text(clock).font(.headline.monospacedDigit()) }
            text
            if let note { noteText(note) }
        }
        .foregroundStyle(Palette.ink)
        .padding(.leading, 16)
        .overlay(alignment: .leading) {
            Capsule().fill(Palette.mark(course.colorToken)).frame(width: 4)
        }
    }

    private var clock: some View {
        let sections = course.startSection == course.endSection
            ? "\(course.startSection)" : "\(course.startSection)–\(course.endSection)"
        return VStack(alignment: .leading, spacing: 0) {
            Text(ends.count == 2 ? ends[0] : sections).font(.headline).foregroundStyle(Palette.ink)
            Text(ends.count == 2 ? ends[1] : "节").font(.subheadline).foregroundStyle(Palette.ink2)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.headline).foregroundStyle(Palette.ink)
            Text(place).font(.subheadline).foregroundStyle(Palette.ink2)
            ForEach(details, id: \.self) { detail in
                Text(detail).font(.subheadline).foregroundStyle(Palette.ink2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func noteText(_ note: LessonNote) -> some View {
        Text(note.text)
            .font(note.live ? .subheadline.weight(.semibold) : .subheadline)
            .monospacedDigit()
            .foregroundStyle(note.live ? Palette.ink : Palette.ink2)
            .fixedSize()
    }
}

extension LessonLine {
    /// Teacher, weeks and clashes, for lists that show more than the day card does.
    var details: [String] {
        [course.teacher, course.weeksText, clashing > 1 ? "时间冲突 · \(clashing) 门" : ""].filter { !$0.isEmpty }
    }
}

// MARK: - Notices of 课表

struct TermNotice: View {
    let week: TeachingWeek
    let open: @MainActor () -> Void

    private var title: String { week == .beforeTerm ? "学期尚未开始" : "当前教学周待确认" }
    private var advice: String { week == .outOfRange ? "日期超出学期范围，点此设置本周" : "点此设置本周" }

    var body: some View {
        Button(action: open) {
            HStack(spacing: Metrics.badgeGap) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.headline).foregroundStyle(Palette.warn)
                    Text(advice).font(.subheadline).foregroundStyle(Palette.ink2)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                RowArrow()
            }
            .cardRow(minHeight: 66)
        }
        .buttonStyle(RowButtonStyle())
        .card(Palette.inset)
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
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("课表尚未同步").font(.headline).foregroundStyle(Palette.warn)
                Text("登录教务系统即可同步，也可以手动新建或从 JSON 文件导入。课表只保存在本机。")
                    .font(.subheadline)
                    .foregroundStyle(Palette.ink2)
            }
            Button(store.school.scope == nil ? "登录并同步课表" : "同步课表") {
                syncSchedule(store, campus: campus, route: $route)
            }
            .buttonStyle(CapsuleButtonStyle(kind: .filled))
            .disabled(store.school.busy)
            .accessibilityIdentifier("schedule.empty.sync")
            if size.isAccessibilitySize {
                VStack(spacing: 10) { otherSources }
            } else {
                HStack(spacing: 10) { otherSources }
            }
            Button {
                action.perform { try await store.loadExampleSchedule(campus: campus) }
            } label: {
                Text("加载示例课表")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.tint)
                    .frame(maxWidth: .infinity, minHeight: Metrics.target)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("schedule.examples")
        }
        .padding(.top, Metrics.inset)
        .padding(.horizontal, Metrics.inset)
        .padding(.bottom, 6)
        .card(Palette.inset)
        .localAction(action)
    }

    @ViewBuilder private var otherSources: some View {
        Button("新建课程") { route = .create }
            .buttonStyle(CapsuleButtonStyle(fill: Palette.paper))
            .accessibilityIdentifier("schedule.empty.add")
        Button("导入课表") { route = .importSchedule }
            .buttonStyle(CapsuleButtonStyle(fill: Palette.paper))
    }
}

struct ExampleScheduleNotice: View {
    let store: AppStore
    var text = "以上为虚构的示例课程"
    @State private var action = LocalAction()

    var body: some View {
        HStack(spacing: 8) {
            Text(text)
                .foregroundStyle(Palette.ink2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                action.perform { try await store.removeExampleSchedule() }
            } label: {
                Text("移除示例")
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.tint)
                    .frame(minHeight: Metrics.target)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("schedule.removeExamples")
        }
        .font(.footnote)
        .padding(.horizontal, Metrics.inset)
        .localAction(action)
    }
}

struct PendingCourseText: View {
    let course: LocalCourse
    static let advice = "手动课程可补全时间，教务课程请到学校系统核对后重新同步。"

    private var facts: String {
        [course.dayTitle, course.sectionsText, course.weeksRaw.isEmpty ? "周次待确认" : course.weeksRaw]
            .joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(course.name).font(.headline).foregroundStyle(Palette.ink)
            Text(facts).font(.subheadline).foregroundStyle(Palette.ink2)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Courses that have no place in the grid yet.
struct PendingCourses: View {
    let courses: [LocalCourse]
    @Binding var route: ScheduleRoute?

    var body: some View {
        if !courses.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle("排课时间待确认", top: 0).accessibilityIdentifier("schedule.pending")
                CardRows(courses) { course in
                    Button { route = course.source == .schoolSynced ? .detail(course) : .edit(course) } label: {
                        HStack(spacing: Metrics.badgeGap) {
                            PendingCourseText(course: course)
                            Text(course.source == .schoolSynced ? "查看" : "补全")
                                .font(.body)
                                .foregroundStyle(Palette.tint)
                        }
                        .cardRow(minHeight: 64)
                    }
                    .buttonStyle(RowButtonStyle())
                }
                .card(Palette.inset)
                Text(PendingCourseText.advice)
                    .font(.footnote)
                    .foregroundStyle(Palette.ink2)
                    .padding(.horizontal, Metrics.inset)
                    .padding(.top, 8)
            }
        }
    }
}
