import SwiftUI
import WikiContract
import WikiCore

struct CourseDetailSheet: View {
    let store: AppStore
    let campus: Campus
    let course: LocalCourse
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false

    var body: some View {
        if editing {
            CourseEditorSheet(store: store, campus: campus, course: course)
        } else {
            NavigationStack {
                CourseDetails(store: store, campus: campus, course: course)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                        if course.source != .schoolSynced {
                            ToolbarItem(placement: .primaryAction) {
                                Button("编辑") { editing = true }.accessibilityIdentifier("course.edit")
                            }
                        }
                    }
            }
            .schoolPrivacyShield()
        }
    }
}

/// Lists everything taught at one place in the grid, or every course without a confirmed time.
struct CourseListSheet: View {
    enum Content { case slot(ScheduleSlot), pending([LocalCourse]) }

    let store: AppStore
    let campus: Campus
    let content: Content
    @Environment(\.dismiss) private var dismiss
    @State private var editing: LocalCourse?

    var body: some View {
        if let editing {
            CourseEditorSheet(store: store, campus: campus, course: editing)
        } else {
            NavigationStack {
                List {
                    switch content {
                    case .slot(let slot):
                        sections(slot)
                    case .pending(let courses):
                        Section {
                            ForEach(courses) { course in
                                row(course) { PendingCourseText(course: course) }
                            }
                        } footer: {
                            Text(PendingCourseText.advice)
                        }
                    }
                }
                .browsingText()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                }
            }
            .schoolPrivacyShield()
        }
    }

    private var title: String {
        guard case .slot(let slot) = content else { return "时间待确认" }
        let sections = slot.start == slot.end ? "\(slot.start)" : "\(slot.start)–\(slot.end)"
        return "\(LocalCourse.dayNames[slot.day - 1]) · 第 \(sections) 节"
    }

    @ViewBuilder private func sections(_ slot: ScheduleSlot) -> some View {
        if !slot.lessons.isEmpty {
            Section {
                ForEach(slot.lessons.map(LessonLine.init)) { line in
                    row(line.course) { LessonRow(line: line, showWeeks: true) }
                }
            } header: {
                Text("本周")
            } footer: {
                if slot.hasConflict { Text("这些课程的上课时间重叠，请核对周次或到教务系统确认。") }
            }
        }
        if !slot.others.isEmpty {
            Section("其他周") {
                ForEach(slot.others) { course in
                    let clock = TodayAgendaEngine.clockRange(for: course, campusTimes: store.times(campus))
                    row(course) { LessonRow(line: LessonLine(course: course, clock: clock), showWeeks: true) }
                }
            }
        }
    }

    private func row(_ course: LocalCourse, @ViewBuilder label: () -> some View) -> some View {
        NavigationLink {
            CourseDetails(store: store, campus: campus, course: course)
                .toolbar {
                    if course.source != .schoolSynced {
                        ToolbarItem(placement: .primaryAction) {
                            Button("编辑") { editing = course }.accessibilityIdentifier("course.edit")
                        }
                    }
                }
        } label: {
            label().padding(.vertical, 4).separatorAtContentEdge()
        }
        .accessibilityIdentifier("slot.course.\(course.startSection)")
    }
}

private struct CourseDetails: View {
    let store: AppStore
    let campus: Campus
    let course: LocalCourse

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(course.color).frame(width: 10, height: 10).accessibilityHidden(true)
                        Text(course.name).font(.title3.bold())
                    }
                    Text("\(course.dayTitle) · \(course.sectionsText)")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
                .padding(.vertical, 2)
                .separatorAtContentEdge()
                .accessibilityElement(children: .combine)
                DirectoryField(label: "地点", text: course.location.isEmpty ? "待定" : course.location)
                DirectoryField(label: "教师", text: course.teacher.isEmpty ? "待定" : course.teacher)
            }
            Section("上课时间") {
                if let time = TodayAgendaEngine.clockRange(for: course, campusTimes: store.times(campus)) {
                    DirectoryField(label: "时间", text: "\(time)（\(campus.title)作息）")
                }
                DirectoryField(label: "周次", text: course.weeksRaw.isEmpty ? "待确认" : course.weeksRaw)
                DirectoryField(label: "学期", text: termTitle(course.termId))
                if course.needsConfirmation {
                    Notice(course.source == .schoolSynced ? "请前往教务系统核对原始时间" : "请编辑并确认周次和节次")
                }
            }
            if !course.note.isEmpty {
                Section("备注") { Text(course.note) }
            }
            Section {
                DirectoryField(label: "来源", text: course.sourceTitle)
            }
        }
        .navigationTitle("课程详情")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CourseEditorSheet: View {
    let store: AppStore
    let campus: Campus
    let course: LocalCourse?
    @State private var draft: Draft
    @State private var action = LocalAction()
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Draft {
        var name, teacher, location, weeks, color, note: String
        var day, start, end: Int

        init(_ course: LocalCourse?, today: Date) {
            name = course?.name ?? ""
            teacher = course?.teacher ?? ""
            location = course?.location ?? ""
            weeks = course?.weeksRaw ?? "1-16周"
            color = course?.colorToken ?? "blue"
            note = course?.note ?? ""
            day = course?.day ?? CampusCalendar.weekday(today)
            start = course?.startSection ?? 1
            end = course?.endSection ?? 2
        }
    }

    init(store: AppStore, campus: Campus, course: LocalCourse? = nil) {
        self.store = store
        self.campus = campus
        self.course = course
        _draft = State(initialValue: Draft(course, today: store.now))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(termTitle(store.termId)) {
                    TextField("课程名称", text: $draft.name)
                        .accessibilityIdentifier("course.name")
                    TextField("教师", text: $draft.teacher)
                    TextField("上课地点", text: $draft.location)
                }
                timing
                weeks
                Section("课程颜色") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 4) {
                        ForEach(LocalCourse.colors, id: \.self) { color in
                            Button { draft.color = color } label: {
                                Circle().fill(LocalCourse.tint(color))
                                    .frame(width: 32, height: 32)
                                    .overlay {
                                        if draft.color == color {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.title3)
                                                .symbolRenderingMode(.palette)
                                                .foregroundStyle(.black, .white)
                                        }
                                    }
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(LocalCourse.colorName(color)))
                            .accessibilityAddTraits(draft.color == color ? .isSelected : [])
                        }
                    }
                }
                Section("备注") {
                    TextField("可选", text: $draft.note, axis: .vertical).lineLimit(2...6)
                }
                if course != nil {
                    Section {
                        Button("删除课程", role: .destructive) { confirmDelete = true }
                            .accessibilityIdentifier("course.delete")
                    }
                }
            }
            .navigationTitle(course == nil ? "新建课程" : "编辑课程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("course.save")
                }
            }
            .confirmationDialog("删除这门课程？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除课程", role: .destructive) {
                    if let course {
                        action.perform {
                            try await store.deleteCourse(course.id)
                            dismiss()
                        }
                    }
                }
                Button("取消", role: .cancel) {}
            }
            .interactiveDismissDisabled(action.running)
            .localAction(action)
        }
    }

    private var timing: some View {
        Section("上课时间") {
            Picker("星期", selection: $draft.day) {
                ForEach(1...7, id: \.self) { day in Text(LocalCourse.dayNames[day - 1]).tag(day) }
            }
            if draft.start == 0, let course {
                Notice("原节次为“\(course.sectionsText)”。请选择正确的节次。")
            }
            Picker("开始节次", selection: Binding(get: { draft.start }, set: { start in
                draft.start = start
                draft.end = max(start, draft.end)
            })) {
                if draft.start == 0 { Text("待确认").tag(0) }
                ForEach(LocalCourse.sections, id: \.self) { section in
                    Text("第 \(section) 节").tag(section)
                }
            }
            Picker("结束节次", selection: $draft.end) {
                if draft.end == 0 { Text("待确认").tag(0) }
                ForEach(max(1, draft.start)...LocalCourse.sections.upperBound, id: \.self) { section in
                    Text("第 \(section) 节").tag(section)
                }
            }
            .disabled(draft.start == 0)
        }
    }

    private var weeks: some View {
        Section {
            TextField("例如 1-8周(单)", text: $draft.weeks)
                .autocorrectionDisabled()
                .accessibilityIdentifier("course.weeks")
            if let weeks = ScheduleParser.teachingWeeks(draft.weeks) {
                let numbers = weeks.map(String.init).joined(separator: ", ")
                Text("第 \(numbers) 周")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                    .accessibilityIdentifier("course.parsedWeeks")
            } else {
                Notice("暂未识别周次，将归入待确认")
                    .accessibilityIdentifier("course.pending")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 220 : 125))]) {
                ForEach(["1-16周", "1-16周(单)", "1-16周(双)", "1-8周"], id: \.self) { text in
                    Button { draft.weeks = text } label: {
                        Text(text).wideButtonLabel()
                    }
                    .buttonStyle(.bordered)
                    .font(.subheadline)
                }
            }
        } header: {
            Text("教学周")
        } footer: {
            Text("可填写第 1 至 25 周的范围、逗号分隔的周次或单双周。")
        }
    }

    private func save() {
        action.perform {
            let weeks = draft.weeks.trimmingCharacters(in: .whitespacesAndNewlines)
            let row = try LocalCourse(id: course?.id ?? UUID(), name: draft.name,
                                      teacher: draft.teacher.trimmingCharacters(in: .whitespacesAndNewlines),
                                      location: draft.location.trimmingCharacters(in: .whitespacesAndNewlines),
                                      day: draft.day, startSection: draft.start, endSection: draft.end,
                                      weeksRaw: weeks, parsedWeeks: ScheduleParser.teachingWeeks(weeks),
                                      sectionsRaw: draft.start == 0 ? (course?.sectionsRaw ?? "") : "",
                                      campus: campus, termId: store.termId, colorToken: draft.color,
                                      note: draft.note, source: course?.source ?? .manual)
            try await store.saveCourse(row)
            dismiss()
        }
    }
}
