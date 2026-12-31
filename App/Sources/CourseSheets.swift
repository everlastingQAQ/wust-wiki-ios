import SwiftUI
import WikiContract
import WikiCore

struct CourseDetailSheet: View {
    let store: AppStore
    let campus: Campus
    let course: LocalCourse
    /// The week on screen when it was opened.
    let week: Int?
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false

    var body: some View {
        if editing {
            CourseEditorSheet(store: store, campus: campus, course: course)
        } else {
            NavigationStack {
                CourseDetails(store: store, campus: campus, course: course, week: week)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } }
                        if course.source != .schoolSynced {
                            ToolbarItem(placement: .primaryAction) {
                                Button("编辑") { editing = true }.accessibilityIdentifier("course.edit")
                            }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .schoolPrivacyShield()
            .dismissWhenObsolete(store, showing: [course])
        }
    }
}

private extension View {
    /// A refresh, another semester or a logout can replace the rows a sheet was opened with. Close it,
    /// because its facts no longer describe the timetable behind it. An open editor stays: it keeps
    /// what was typed, and the store refuses to save over a changed row.
    func dismissWhenObsolete(_ store: AppStore, showing courses: [LocalCourse]) -> some View {
        modifier(ObsoleteDismissal(obsolete: store.isObsolete(courses)))
    }
}

private struct ObsoleteDismissal: ViewModifier {
    let obsolete: Bool
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.onChange(of: obsolete, initial: true) { _, obsolete in
            if obsolete { dismiss() }
        }
    }
}

private struct CloseButton: View {
    let close: @MainActor () -> Void

    var body: some View {
        Button(action: close) { Label("关闭", systemImage: "xmark") }
            .labelStyle(.iconOnly)
            .tint(Palette.ink)
            .accessibilityIdentifier("course.close")
    }
}

/// Lists everything taught at one place in the grid, or every course without a confirmed time.
struct CourseListSheet: View {
    enum Content { case slot(ScheduleSlot), pending([LocalCourse]) }

    let store: AppStore
    let campus: Campus
    let content: Content
    let week: Int?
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
                            ForEach(courses, id: \.rowID) { course in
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
                    ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .schoolPrivacyShield()
            .dismissWhenObsolete(store, showing: shown)
        }
    }

    private var shown: [LocalCourse] {
        switch content {
        case .slot(let slot): slot.courses
        case .pending(let courses): courses
        }
    }

    private var viewed: ViewedWeek? { week.map { ViewedWeek(number: $0, current: store.teachingWeek.number) } }

    private func line(_ line: LessonLine) -> LessonLine {
        var line = line
        line.isExample = store.labelledExamples(store.courses).contains(line.id)
        return line
    }

    private var title: String {
        guard case .slot(let slot) = content else { return "排课时间待确认" }
        let sections = slot.start == slot.end ? "\(slot.start)" : "\(slot.start)–\(slot.end)"
        return "\(LocalCourse.dayNames[slot.day - 1]) · 第 \(sections) 节"
    }

    @ViewBuilder private func sections(_ slot: ScheduleSlot) -> some View {
        if !slot.lessons.isEmpty {
            Section {
                ForEach(slot.lessons.map { line(LessonLine($0)) }) { line in
                    row(line.course) { LessonRow(line: line, details: line.details) }
                }
            } header: {
                Text(viewed?.title ?? "本周")
            } footer: {
                if slot.hasConflict { Text("这些课程的上课时间重叠，请核对周次或到教务系统确认。") }
            }
        }
        if !slot.others.isEmpty {
            Section("其他周") {
                ForEach(slot.others, id: \.rowID) { course in
                    let clock = TodayAgendaEngine.clockRange(for: course, campusTimes: store.times(campus))
                    let line = line(LessonLine(course: course, clock: clock))
                    row(course) { LessonRow(line: line, details: line.details) }
                }
            }
        }
    }

    private func row(_ course: LocalCourse, @ViewBuilder label: () -> some View) -> some View {
        NavigationLink {
            CourseDetails(store: store, campus: campus, course: course, week: week)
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

/// The course's colour, name and time, then one fact to a row.
private struct CourseDetails: View {
    let store: AppStore
    let campus: Campus
    let course: LocalCourse
    let week: Int?

    /// Opened without a week, the course is compared with the current one.
    private var viewed: ViewedWeek? {
        let current = store.teachingWeek.number
        return (week ?? current).map { ViewedWeek(number: $0, current: current) }
    }

    private var time: String {
        TodayAgendaEngine.clockRange(for: course, campusTimes: store.times(campus)) ?? "待确认"
    }

    var body: some View {
        List {
            Section {
                fact("时间", time)
                fact("地点", course.location.isEmpty ? "待定" : course.location)
                fact("教师", course.teacher.isEmpty ? "待定" : course.teacher)
                fact("周次", course.weeksRaw.isEmpty ? "待确认" : course.weeksText)
                fact("学期", termTitle(course.termId))
                fact("来源", store.isExample(course) ? "虚构示例" : course.sourceTitle)
                if course.needsConfirmation {
                    Notice(course.source == .schoolSynced ? "请前往教务系统核对原始时间" : "请编辑并确认周次和节次")
                }
            } header: {
                heading
            }
            if !course.note.isEmpty {
                Section("备注") { Text(course.note) }
            }
        }
        .navigationTitle("课程详情")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var heading: some View {
        HStack(spacing: 12) {
            Capsule().fill(Palette.mark(course.colorToken)).frame(width: 5, height: 50).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(course.name).font(.title2.bold()).foregroundStyle(Palette.ink)
                Text("\(course.dayTitle) · \(course.sectionsText)").font(.body).foregroundStyle(Palette.ink2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let viewed, let note = viewed.note(course) {
                Text(note)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(viewed.isTaught(course) == true ? Palette.tint : Palette.ink2)
            }
        }
        .textCase(nil)
        // A list moves its headers inwards. This one stands on the card's edge.
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 16, trailing: 0))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func fact(_ name: String, _ value: String) -> some View {
        LabeledContent {
            Text(value).foregroundStyle(Palette.ink2).multilineTextAlignment(.trailing)
        } label: {
            Text(name).foregroundStyle(Palette.ink)
        }
        .font(.body.monospacedDigit())
        .listRowInsets(EdgeInsets(top: 0, leading: Metrics.inset, bottom: 0, trailing: Metrics.inset))
        .frame(minHeight: 47)
    }
}

struct CourseEditorSheet: View {
    let store: AppStore
    let course: LocalCourse?
    @State private var draft: Draft
    @State private var action = LocalAction()
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Draft {
        var name, teacher, location, weeks, color, note: String
        var day, start, end: Int
        /// Fixed when the form opens. A sync that changes the displayed semester never moves the course.
        let term: String
        let campus: Campus

        init(_ course: LocalCourse?, term: String, campus: Campus, day: Int, start: Int) {
            self.term = course?.termId ?? term
            self.campus = course?.campus ?? campus
            name = course?.name ?? ""
            teacher = course?.teacher ?? ""
            location = course?.location ?? ""
            weeks = course?.weeksRaw ?? "1-16周"
            color = course?.colorToken ?? "blue"
            note = course?.note ?? ""
            self.day = course?.day ?? day
            self.start = course?.startSection ?? start
            end = course?.endSection ?? min(start + 1, LocalCourse.sections.upperBound)
        }
    }

    /// `day` and `start` fill in the place that was touched in the timetable.
    init(store: AppStore, campus: Campus, course: LocalCourse? = nil, day: Int? = nil, start: Int = 1) {
        self.store = store
        self.course = course
        _draft = State(initialValue: Draft(course, term: store.termId, campus: campus,
                                           day: day ?? CampusCalendar.weekday(store.now), start: start))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(termTitle(draft.term)) {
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
                                Circle().fill(Palette.course(color))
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
                    .foregroundStyle(Palette.ink2)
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
                    .tint(Palette.tint)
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
                                      campus: draft.campus, termId: draft.term, colorToken: draft.color,
                                      note: draft.note, source: course?.source ?? .manual)
            try await store.saveCourse(row, replacing: course)
            dismiss()
        }
    }
}
