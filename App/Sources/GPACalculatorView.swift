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

/// Which grades count. One attempt per course is chosen at first, and every tap overrides that choice.
struct GradeSelection: Equatable {
    private var choices: [UUID: Bool] = [:]

    func contains(_ entry: LocalGradeEntry, in entries: [LocalGradeEntry]) -> Bool {
        guard Self.isValid(entry) else { return false }
        return choices[entry.id] ?? Self.defaults(entries).contains(entry.id)
    }

    func selected(in entries: [LocalGradeEntry]) -> [LocalGradeEntry] {
        let defaults = Self.defaults(entries)
        return entries.filter { Self.isValid($0) && (choices[$0.id] ?? defaults.contains($0.id)) }
    }

    mutating func toggle(_ entry: LocalGradeEntry, in entries: [LocalGradeEntry]) {
        guard Self.isValid(entry) else { return }
        choices[entry.id] = !contains(entry, in: entries)
    }

    static func isValid(_ entry: LocalGradeEntry) -> Bool {
        GPACalculator.skipReason(credit: entry.credit, point: entry.point) == nil
    }

    /// The latest valid attempt of each course. A retake or makeup wins within one term. Courses without
    /// a code cannot be compared, so each of them counts.
    static func defaults(_ entries: [LocalGradeEntry]) -> Set<UUID> {
        Set(groups(entries.filter(isValid)).compactMap { $0.first?.id })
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

struct GPACalculatorView: View {
    enum Source: Hashable { case manual, school }

    let store: AppStore
    /// 成绩查询 asks for the school's grades. 绩点计算 starts with the grades typed in by hand.
    private let requested: Source
    @State private var source: Source
    @State private var selection = GradeSelection()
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
                if schoolMode, let message = store.school.failureMessage { Notice(message).cardRow().card() }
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
            GradeSummaryCard(selected: GPACalculator.summarize(selection.selected(in: rows)).allAttempts,
                             all: GPACalculator.summarize(rows))
            SectionTitle("课程")
            CardRows(GradeSelection.ordered(rows), separator: GradeRow.separator) { row($0) }.card()
            footnote
        }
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

    private func row(_ entry: LocalGradeEntry) -> some View {
        GradeRow(entry: entry, selected: selection.contains(entry, in: rows), opens: !schoolMode) {
            selection.toggle(entry, in: rows)
        } edit: {
            editor = .edit(entry)
        }
    }

    private func refresh() {
        Task { await store.refreshSchoolGrades() }
    }

    /// Opening 成绩查询 is the request to fetch grades. Right after login the timetable syncs first,
    /// so this waits for it. A failure stays on screen until the user refreshes.
    private func loadRequestedGrades() {
        guard requested == .school, schoolMode, store.school.scope != nil, !store.school.busy,
              store.school.grades == nil, store.school.failure == nil else { return }
        refresh()
    }
}

/// The average of the chosen grades, then that of every attempt.
private struct GradeSummaryCard: View {
    let selected: GPACalculator.Result?
    let all: GPACalculator.Summary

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
                    Text(selected.map { "选中 " + amount($0) } ?? "未选中课程")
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
            if all.allAttempts != nil, all.latestAttempt == nil {
                Notice("无法确定最近一次成绩，请检查同一课程的学期格式或重复记录。", font: .footnote)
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
    /// The text opens the form.
    let opens: Bool
    let toggle: @MainActor () -> Void
    let edit: @MainActor () -> Void
    @Environment(\.dynamicTypeSize) private var size

    private var reason: GPACalculator.SkipReason? { GPACalculator.skipReason(credit: entry.credit, point: entry.point) }

    private var facts: String {
        let kind = entry.attemptType == .regular ? "" : entry.attemptType.title
        let credit = entry.credit.isEmpty ? "未填学分" : "\(entry.credit) 学分"
        let score = entry.scoreText.isEmpty || Double(entry.scoreText) == nil ? entry.scoreText : "成绩 \(entry.scoreText)"
        let replaced = entry.replacementTerm ?? ""
        return [kind, entry.term, credit, score, replaced.contains { $0.isNumber } ? "补重学期 \(replaced)" : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var result: String {
        if entry.point.isEmpty { return "未填绩点" }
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
