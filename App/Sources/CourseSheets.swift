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
                List {
                    Section {
                        Text(course.name).font(.title2.bold())
                        DirectoryField(label: "教师", text: course.teacher.isEmpty ? "待定" : course.teacher)
                        DirectoryField(label: "地点", text: course.location.isEmpty ? "待定" : course.location)
                    }
                    Section("上课时间") {
                        DirectoryField(label: "学期", text: course.termId)
                        DirectoryField(label: "每周", text: "\(course.dayTitle) · \(course.sectionsText)")
                        if let time = TodayAgendaEngine.clockRange(for: course, campusTimes: store.times(campus)) {
                            DirectoryField(label: campus.title + "作息", text: time)
                        }
                        DirectoryField(label: "周次", text: course.weeksRaw.isEmpty ? "待确认" : course.weeksRaw)
                        if course.needsConfirmation {
                            Label(course.source == .schoolSynced ? "请前往教务系统核对原始时间" : "请编辑并确认周次和节次",
                                  systemImage: "exclamationmark.triangle")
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
                Section(store.termId) {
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
                Label("原节次为“\(course.sectionsText)”。请选择正确的节次。", systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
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
                    .font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityIdentifier("course.parsedWeeks")
            } else {
                Label("暂未识别周次，将归入待确认", systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .accessibilityIdentifier("course.pending")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 220 : 125))]) {
                ForEach(["1-16周", "1-16周(单)", "1-16周(双)", "1-8周"], id: \.self) { text in
                    Button { draft.weeks = text } label: {
                        Text(text).frame(maxWidth: .infinity, minHeight: 32)
                    }.buttonStyle(.bordered).font(.subheadline)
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
