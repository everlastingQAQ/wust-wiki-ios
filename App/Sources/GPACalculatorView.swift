import SwiftUI
import SchoolSession
import WikiContract
import WikiCore

extension GradeAttemptType {
    var title: String {
        switch self {
        case .regular: "常规"
        case .retake: "重修"
        case .makeup: "补考"
        }
    }
}

extension GPACalculator.SkipReason {
    /// An empty field is unfinished, not wrong, so it reads differently from an invalid number.
    func title(credit: String, point: String) -> String {
        switch self {
        case .invalidCredit: credit.isEmpty ? "未填写学分" : "学分须为正数"
        case .invalidPoint: point.isEmpty ? "未填写绩点" : "绩点须为非负数"
        case .invalidCreditAndPoint: credit.isEmpty && point.isEmpty ? "未填写学分和绩点" : "学分和绩点均无效"
        }
    }
}

/// Which grades count. The calculator chooses the latest attempt of each course, and every tap overrides
/// that choice. Where it cannot decide between two attempts, neither counts until the person picks one.
struct GradeSelection: Equatable {
    private var choices: [UUID: Bool] = [:]

    /// `latest` comes from one summary of the same entries, so nothing is grouped again for each row.
    func ids(in entries: [LocalGradeEntry], latest: Set<UUID>) -> Set<UUID> {
        Set(entries.filter { Self.isValid($0) && (choices[$0.id] ?? latest.contains($0.id)) }.map(\.id))
    }

    func contains(_ entry: LocalGradeEntry, in entries: [LocalGradeEntry]) -> Bool {
        ids(in: entries, latest: GPACalculator.summarize(entries).latestIDs).contains(entry.id)
    }

    func selected(in entries: [LocalGradeEntry]) -> [LocalGradeEntry] {
        let ids = ids(in: entries, latest: GPACalculator.summarize(entries).latestIDs)
        return entries.filter { ids.contains($0.id) }
    }

    mutating func toggle(_ entry: LocalGradeEntry, in entries: [LocalGradeEntry]) {
        let summary = GPACalculator.summarize(entries)
        toggle(entry, selected: ids(in: entries, latest: summary.latestIDs).contains(entry.id), summary: summary)
    }

    mutating func toggle(_ entry: LocalGradeEntry, selected: Bool, summary: GPACalculator.Summary) {
        guard Self.isValid(entry) else { return }
        choices[entry.id] = !selected
        // Tied attempts exclude each other, because only one of them can be the result of the course.
        guard !selected, let ties = summary.unresolved.first(where: { $0.contains(entry.id) }) else { return }
        for other in ties where other != entry.id { choices[other] = false }
    }

    static func isValid(_ entry: LocalGradeEntry) -> Bool {
        GPACalculator.skipReason(credit: entry.credit, point: entry.point) == nil
    }

    /// Attempts of one course stand together, the latest first. Courses keep the order they were added in.
    static func ordered(_ entries: [LocalGradeEntry]) -> [LocalGradeEntry] { groups(entries).flatMap { $0 } }

    private static func groups(_ entries: [LocalGradeEntry]) -> [[LocalGradeEntry]] {
        var keys: [String] = []
        var groups: [String: [LocalGradeEntry]] = [:]
        for entry in entries {
            let code = entry.code.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = code.isEmpty ? entry.id.uuidString : code
            if groups[key] == nil { keys.append(key) }
            groups[key, default: []].append(entry)
        }
        return keys.compactMap { key in
            groups[key]?.enumerated().sorted { first, second in
                let (a, b) = (rank(first.element), rank(second.element))
                // The newer record wins when nothing else decides.
                return a == b ? first.offset > second.offset : a > b
            }.map(\.element)
        }
    }

    private static func rank(_ entry: LocalGradeEntry) -> (String, Int) {
        let replacement = entry.replacementTerm?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // The school writes "-" or "/" when a grade replaces nothing.
        let term = replacement.allSatisfy { "-/—".contains($0) } ? entry.term : replacement
        return (term.trimmingCharacters(in: .whitespacesAndNewlines), entry.attemptType == .regular ? 0 : 1)
    }
}

/// Everything the page needs from one set of grades and choices, worked out once.
struct GradeBook {
    let ordered: [LocalGradeEntry]
    let all: GPACalculator.Summary
    let selectedIDs: Set<UUID>
    let selected: GPACalculator.Result?
    /// Rows of courses that still wait for a choice.
    let undecided: Set<UUID>
    let undecidedCourses: Int
    /// The person changed what counts, so the average is their own trial.
    let isCustom: Bool

    init(_ entries: [LocalGradeEntry], selection: GradeSelection) {
        ordered = GradeSelection.ordered(entries)
        all = GPACalculator.summarize(entries)
        let ids = selection.ids(in: entries, latest: all.latestIDs)
        selectedIDs = ids
        selected = GPACalculator.summarize(entries.filter { ids.contains($0.id) }).allAttempts
        let open = all.unresolved.filter { ids.isDisjoint(with: $0) }
        undecided = Set(open.flatMap { $0 })
        undecidedCourses = open.count
        isCustom = ids != all.latestIDs
    }
}

struct GPACalculatorView: View {
    enum Source: Hashable { case manual, school }

    let store: AppStore
    /// 成绩查询 asks for the school's grades. 绩点计算 starts with the grades typed in by hand.
    private let requested: Source
    @State private var source: Source
    // Choices never move between sources, accounts or snapshots of the school's grades.
    @State private var manualSelection = GradeSelection()
    @State private var schoolSelection = GradeSelection()
    @State private var editor: Editor?
    @State private var action = LocalAction()
    @Environment(\.pageMargin) private var margin

    init(store: AppStore, source: Source = .manual) {
        self.store = store
        requested = source
        _source = State(initialValue: source)
    }

    private var schoolMode: Bool { source == .school }
    private var rows: [LocalGradeEntry] {
        schoolMode ? (store.school.grades?.entries ?? []) : store.grades
    }

    private enum Editor: Identifiable {
        case add, edit(LocalGradeEntry)
        var id: String {
            switch self {
            case .add: "new"
            case .edit(let entry): entry.id.uuidString
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                account
                content
            }
            .padding(.horizontal, margin)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
        .browsingText()
        .background(Palette.canvas)
        .navigationTitle(schoolMode ? "成绩查询" : "绩点计算")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { trailingButton }
        }
        .sheet(item: $editor) { destination in
            switch destination {
            case .add: GradeEditorSheet(store: store).schoolPrivacyShield()
            case .edit(let entry): GradeEditorSheet(store: store, entry: entry).schoolPrivacyShield()
            }
        }
        .localAction(action)
        .onChange(of: store.school.scope) { source = .manual }
        .onChange(of: store.school.gradeRevision) { schoolSelection = GradeSelection() }
        .onChange(of: store.school.busy, initial: true) { loadRequestedGrades() }
        .schoolPrivacyShield()
    }

    @ViewBuilder private var trailingButton: some View {
        if schoolMode {
            Button { refresh() } label: {
                if store.school.busy { ProgressView() } else { Label("刷新教务成绩", systemImage: "arrow.clockwise") }
            }
            .disabled(store.school.busy || store.school.scope == nil)
            .accessibilityIdentifier("gpa.refresh")
        } else {
            Button { editor = .add } label: { Label("添加成绩", systemImage: "plus") }
                .disabled(store.local.problems[.grades] != nil)
                .accessibilityIdentifier("gpa.add")
        }
    }

    /// Only for people with a school account: where the grades come from, and whether the sync worked.
    @ViewBuilder private var account: some View {
        if case .expired = store.school.state {
            Notice("教务会话已过期，请在“个人”中重新登录。", symbol: "lock.fill").cardRow().card()
                .padding(.bottom, Metrics.cardSpacing)
        } else if store.school.scope != nil {
            VStack(alignment: .leading, spacing: 14) {
                Picker("成绩来源", selection: $source) {
                    Text("手动成绩").tag(Source.manual)
                    Text("教务同步成绩").tag(Source.school)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("gpa.source")
                if schoolMode, let message = store.school.sessionMessage ?? store.school.gradeMessage { Notice(message).cardRow().card() }
            }
            .padding(.bottom, Metrics.cardSpacing)
        }
    }

    @ViewBuilder private var content: some View {
        if !schoolMode && store.local.problems[.grades] != nil {
            Notice("本机成绩暂时无法读取。请在“个人”中查看数据状态。").cardRow().card()
        } else if schoolMode && store.school.grades == nil {
            message(store.school.busy ? "正在连接教务系统…" : "尚未获取成绩，轻点右上角刷新后查看。")
        } else if rows.isEmpty {
            if schoolMode { message("教务系统暂无成绩") } else { empty }
        } else {
            grades(GradeBook(rows, selection: schoolMode ? schoolSelection : manualSelection))
        }
    }

    @ViewBuilder private func grades(_ book: GradeBook) -> some View {
        GradeSummaryCard(book: book)
        SectionTitle("课程")
        CardRows(book.ordered, separator: GradeRow.separator) { row($0, in: book) }.card()
        footnote
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.body).foregroundStyle(Palette.ink2).cardRow().card()
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("还没有成绩").font(.headline).foregroundStyle(Palette.ink)
                Text("成绩仅存于本机，无需登录。示例成绩均为虚构。").font(.subheadline).foregroundStyle(Palette.ink2)
            }
            Button("添加第一条成绩") { editor = .add }.buttonStyle(CapsuleButtonStyle(kind: .filled))
            Button("加载示例成绩") { action.perform { try await store.loadExampleGrades() } }
                .buttonStyle(CapsuleButtonStyle())
                .accessibilityIdentifier("gpa.examples")
        }
        .padding(Metrics.inset)
        .card()
    }

    private var footnote: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("同一门课默认选中最近一次成绩。个人试算，以教务系统为准。").accessibilityIdentifier("gpa.disclaimer")
            if schoolMode { Text("教务成绩只读，仅在本次运行中保留，不与手动成绩合并计算。") }
        }
        .font(.footnote)
        .foregroundStyle(Palette.ink2)
        .padding(.horizontal, Metrics.inset)
        .padding(.top, 12)
    }

    private func row(_ entry: LocalGradeEntry, in book: GradeBook) -> some View {
        let selected = book.selectedIDs.contains(entry.id)
        return GradeRow(entry: entry, selected: selected, undecided: book.undecided.contains(entry.id),
                        opens: !schoolMode) {
            if schoolMode {
                schoolSelection.toggle(entry, selected: selected, summary: book.all)
            } else {
                manualSelection.toggle(entry, selected: selected, summary: book.all)
            }
        } edit: {
            editor = .edit(entry)
        }
    }

    private func refresh() {
        Task { await store.refreshSchoolGrades() }
    }

    /// Opening 成绩查询 is the request to fetch grades. Right after login the timetable syncs first,
    /// so this waits for it. A timetable that failed does not matter here. A failed grade request stays
    /// on screen until the user refreshes, so this never repeats itself.
    private func loadRequestedGrades() {
        guard requested == .school, schoolMode, store.school.scope != nil, !store.school.busy,
              store.school.grades == nil, store.school.gradeFailure == nil, store.school.sessionFailure == nil else { return }
        refresh()
    }
}

/// The average of the chosen grades, then that of every attempt.
private struct GradeSummaryCard: View {
    let book: GradeBook

    private var all: GPACalculator.Summary { book.all }
    /// Without a decision for every course, there is no single average to show.
    private var selected: GPACalculator.Result? { book.undecidedCourses == 0 ? book.selected : nil }

    private var choice: String {
        if book.undecidedCourses > 0 { return "\(book.undecidedCourses) 门课程待选择" }
        return selected.map { (book.isCustom ? "自选 " : "选中 ") + amount($0) } ?? "未选中课程"
    }

    private func average(_ result: GPACalculator.Result?) -> String {
        result?.gpa.formatted(.number.precision(.fractionLength(2))) ?? "—"
    }

    private func amount(_ result: GPACalculator.Result) -> String {
        "\(result.count) 门 · \(result.credits.formatted(.number)) 学分"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                IconBadge(symbol: EntryIcon.gpa.symbol, hue: EntryIcon.gpa.hue, size: .summary)
                VStack(alignment: .leading, spacing: 0) {
                    Text("加权平均绩点").font(.subheadline).foregroundStyle(Palette.ink2)
                    Text(average(selected))
                        .font(.largeTitle.bold().monospacedDigit())
                        .foregroundStyle(Palette.ink)
                        .contentTransition(.numericText())
                        .accessibilityLabel(Text("加权平均绩点，\(selected == nil ? "暂无结果" : average(selected))"))
                        .accessibilityIdentifier("gpa.latest")
                    Text(choice)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Palette.ink2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 18)
            .padding(.horizontal, Metrics.inset)
            HStack(spacing: 12) {
                Text("全部尝试").foregroundStyle(Palette.ink).frame(maxWidth: .infinity, alignment: .leading)
                if let result = all.allAttempts { Text(amount(result)).foregroundStyle(Palette.ink2) }
                Text(average(all.allAttempts)).font(.headline.monospacedDigit()).foregroundStyle(Palette.ink)
            }
            .font(.body.monospacedDigit())
            .cardRow(minHeight: 50, vertical: 6)
            .overlay(alignment: .top) { RowDivider() }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("gpa.all")
            if !all.unresolved.isEmpty {
                Notice(book.undecidedCourses > 0
                        ? "无法确定这些课程的最近一次成绩，请在下方各选一条计入，或检查学期格式和重复记录。"
                        : "部分课程无法确定最近一次成绩，当前平均绩点按你的选择试算。", font: .footnote)
                    .accessibilityIdentifier("gpa.unresolved")
                    .cardRow(minHeight: 50)
                    .overlay(alignment: .top) { RowDivider() }
            }
        }
        .card()
    }
}

/// A check circle, then the course. Grades typed in by hand open their form, synced ones only toggle.
private struct GradeRow: View {
    private static let circle: CGFloat = 24
    static let separator = Metrics.inset + circle + Metrics.badgeGap

    let entry: LocalGradeEntry
    let selected: Bool
    /// Equal attempts of this course wait for a choice.
    let undecided: Bool
    /// The text opens the form.
    let opens: Bool
    let toggle: @MainActor () -> Void
    let edit: @MainActor () -> Void
    @Environment(\.dynamicTypeSize) private var size

    private var reason: GPACalculator.SkipReason? { GPACalculator.skipReason(credit: entry.credit, point: entry.point) }

    private var facts: String {
        let kind = entry.attemptType == .regular ? "" : entry.attemptType.title
        let credit = entry.credit.isEmpty ? (opens ? "未填学分" : "无学分") : "\(entry.credit) 学分"
        let score = entry.scoreText.isEmpty || Double(entry.scoreText) == nil ? entry.scoreText : "成绩 \(entry.scoreText)"
        let replaced = entry.replacementTerm ?? ""
        // The school's own remark, such as 免修 or 缓考. It also explains a row that does not count.
        let status = opens ? "" : entry.note.components(separatedBy: " · ").filter { $0 != kind && $0 != score }
            .joined(separator: " · ")
        return [kind, entry.term, credit, score, status, replaced.contains { $0.isNumber } ? "补重学期 \(replaced)" : "",
                opens || reason == nil ? "" : "不计入", undecided ? "待选择" : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var result: String {
        if entry.point.isEmpty { return opens ? "未填绩点" : "无绩点" }
        if let reason { return reason.title(credit: entry.credit, point: entry.point) }
        let locale = Locale(identifier: "en_US_POSIX")
        return Decimal(string: entry.point, locale: locale)?
            .formatted(.number.precision(.fractionLength(1...2)).locale(locale)) ?? entry.point
    }

    var body: some View {
        if opens {
            HStack(spacing: 0) {
                Button(action: toggle) {
                    mark
                        .padding(.leading, Metrics.inset)
                        .padding(.trailing, Metrics.badgeGap)
                        .frame(minHeight: 64, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(reason != nil)
                .accessibilityLabel(Text("计入 \(entry.name)"))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("grade.toggle")
                Button(action: edit) { text.padding(.trailing, Metrics.inset).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityHint("编辑成绩")
                    .accessibilityIdentifier("grade.row")
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Button(action: toggle) {
                HStack(spacing: Metrics.badgeGap) {
                    mark
                    text
                }
                .padding(.horizontal, Metrics.inset)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowButtonStyle())
            .disabled(reason != nil)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("school.grade.row")
        }
    }

    private var mark: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 23))
            .symbolRenderingMode(.palette)
            .foregroundStyle(selected ? Palette.onTint : Palette.ink3, Palette.tintFill)
            .opacity(reason == nil ? 1 : 0.4)
            .frame(width: Self.circle, height: Self.circle)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var text: some View {
        if size.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                names
                point
            }
            .padding(.vertical, 10)
        } else {
            HStack(spacing: Metrics.badgeGap) {
                names
                point
            }
            .padding(.vertical, 8)
            .frame(minHeight: 64)
        }
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(entry.name).font(.headline).foregroundStyle(reason == nil ? Palette.ink : Palette.ink2)
            Text(facts).font(.subheadline.monospacedDigit()).foregroundStyle(Palette.ink2)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var point: some View {
        Text(result)
            .font(reason == nil ? .headline.monospacedDigit() : .subheadline)
            .foregroundStyle(reason == nil ? Palette.ink : Palette.ink2)
    }
}
