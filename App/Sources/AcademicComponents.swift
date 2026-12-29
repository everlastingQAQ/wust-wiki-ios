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
                Text("本机数据没有更改。请检查存储空间，或在“我的”中查看本机数据状态后重试。")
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

enum ScheduleRoute: Identifiable {
    case terms, create, detail(LocalCourse), edit(LocalCourse), importSchedule, exportSchedule

    var id: String {
        switch self {
        case .terms: "terms"
        case .create: "create"
        case .detail(let course): "detail.\(course.id)"
        case .edit(let course): "edit.\(course.id)"
        case .importSchedule: "import"
        case .exportSchedule: "export"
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
            case .edit(let course):
                CourseEditorSheet(store: store, campus: campus, course: course)
            case .importSchedule:
                ScheduleImportExportSheet(store: store, campus: campus, mode: .importSchedule)
            case .exportSchedule:
                ScheduleImportExportSheet(store: store, campus: campus, mode: .exportSchedule)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !store.undoImportedIDs.isEmpty {
                UndoImportBanner(store: store)
            }
        }
    }
}

private struct UndoImportBanner: View {
    let store: AppStore
    @State private var action = LocalAction()

    var body: some View {
        HStack {
            Button {
                action.perform { try await store.undoImport() }
            } label: {
                Label("撤销本次导入", systemImage: "arrow.uturn.backward")
                    .font(.body.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("schedule.undo")
            Spacer()
            Button { store.dismissUndo() } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }.accessibilityLabel("关闭撤销提示")
        }
        .padding(.horizontal)
        .background(.bar)
        .localAction(action)
    }
}

struct TermNotice: View {
    let week: TeachingWeek
    let open: @MainActor () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: "calendar.badge.exclamationmark").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text(week == .beforeTerm ? "学期尚未开始" : "当前教学周待确认")
                        .font(.headline).foregroundStyle(.primary)
                    Text(week == .outOfRange ? "日期超出学期范围，点此设置本周" : "点此设置本周")
                        .font(.subheadline).foregroundStyle(.tint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("本学期还没有课程").font(.title3.bold())
            Text("手动添加课程，或从 JSON 文件导入。课表只保存在本机。")
                .foregroundStyle(.secondary)
            Button { route = .create } label: {
                Label("新建课程", systemImage: "plus")
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("schedule.empty.add")
            Button { route = .importSchedule } label: {
                Label("导入课表", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.bordered)
            Button("加载示例课表") {
                action.perform { try await store.loadExampleSchedule(campus: campus) }
            }
            .buttonStyle(.borderless)
            .frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityIdentifier("schedule.examples")
        }
        .padding(.vertical, 6)
        .localAction(action)
    }
}

struct ExampleScheduleNotice: View {
    let store: AppStore
    @State private var action = LocalAction()

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("示例课程均为虚构，编辑后可保留。").font(.footnote).foregroundStyle(.secondary)
            Button("移除示例课表") {
                action.perform { try await store.removeExampleSchedule() }
            }
            .buttonStyle(.borderless)
            .frame(minHeight: 44)
            .accessibilityIdentifier("schedule.removeExamples")
        }
        .localAction(action)
    }
}

struct CourseRow: View {
    let course: LocalCourse
    var lesson: ScheduledLesson?
    var showWeeks = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(course.sectionsText).font(.subheadline.weight(.semibold))
                if let time = lesson?.clockRange {
                    Text(time).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: size.isAccessibilitySize ? nil : 92, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Circle().fill(course.color).frame(width: 9, height: 9).accessibilityHidden(true)
                    Text(course.name).font(.headline)
                }
                if course.source == .schoolSynced { SchoolCourseBadge() }
                if !course.location.isEmpty || !course.teacher.isEmpty {
                    Text([course.location, course.teacher].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let lesson, lesson.hasConflict {
                    Label("时间冲突 · \(lesson.columnCount) 门", systemImage: "exclamationmark.triangle")
                        .font(.footnote.weight(.medium))
                }
                if showWeeks { Text(course.weeksRaw).font(.footnote).foregroundStyle(.secondary) }
                if lesson?.status == .finished {
                    Text("已结束").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct PendingCourses: View {
    let courses: [LocalCourse]
    @Binding var route: ScheduleRoute?

    var body: some View {
        if !courses.isEmpty {
            Section {
                ForEach(courses) { course in
                    Button { route = course.source == .schoolSynced ? .detail(course) : .edit(course) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(course.name).font(.headline)
                            Text([course.dayTitle, course.sectionsText, course.weeksRaw.isEmpty ? "周次待确认" : course.weeksRaw]
                                .joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(.secondary)
                            Text(course.source == .schoolSynced ? "教务同步 · 查看原始时间" : "编辑时间")
                                .font(.footnote).foregroundStyle(.tint)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("时间待确认课程").accessibilityIdentifier("schedule.pending")
            } footer: {
                Text("手动课程可补全时间，教务课程请到学校系统核对后重新同步。")
            }
        }
    }
}

struct SchoolCourseBadge: View {
    var body: some View {
        Label("教务同步", systemImage: "building.columns")
            .font(.caption.weight(.medium))
            .foregroundStyle(.tint)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Color.accentColor.opacity(0.10), in: Capsule())
    }
}
