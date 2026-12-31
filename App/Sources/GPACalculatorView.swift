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

struct GPACalculatorView: View {
    enum Source: Hashable { case manual, school }

    let store: AppStore
    /// 成绩查询 asks for the school's grades. 绩点计算 starts with the grades typed in by hand.
    private let requested: Source
    @State private var source: Source
    @State private var editor: Editor?
    @State private var action = LocalAction()
    @State private var confirmClear = false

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
        let summary = GPACalculator.summarize(rows)
        List {
            if case .expired = store.school.state {
                Notice("教务会话已过期，请在“个人”中重新登录。", symbol: "lock.fill", tint: .secondary)
            } else if store.school.scope != nil {
                Section {
                    Picker("成绩来源", selection: $source) {
                        Text("手动成绩").tag(Source.manual)
                        Text("教务同步成绩").tag(Source.school)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("gpa.source")
                    if schoolMode {
                        Button { refresh() } label: {
                            HStack {
                                Text(store.school.busy ? "正在连接教务系统" : "刷新教务成绩")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if store.school.busy {
                                    ProgressView()
                                } else {
                                    Image(systemName: "arrow.clockwise").accessibilityHidden(true)
                                }
                            }
                        }
                        .disabled(store.school.busy)
                        if let failure = store.school.failure { Notice(failure.schoolMessage) }
                    }
                } footer: {
                    if schoolMode { Text("教务成绩只读，仅在本次运行中保留。两种来源分别试算，不会重复计入。") }
                }
            }
            if !schoolMode && store.local.problems[.grades] != nil {
                Notice("本机成绩暂时无法读取。请在“个人”中查看数据状态。")
            } else if schoolMode && store.school.grades == nil {
                if !store.school.busy {
                    Text("尚未获取成绩，轻点刷新后查看。").foregroundStyle(Color.secondary)
                }
            } else {
                Section {
                    GradeSummaryCard(summary: summary)
                    skipped(summary)
                } footer: {
                    Text("个人试算，以教务系统为准。")
                        .accessibilityIdentifier("gpa.disclaimer")
                }
                if schoolMode {
                    Section("教务同步成绩 · \(rows.count) 条") {
                        if rows.isEmpty { Text("教务系统暂无成绩").foregroundStyle(Color.secondary) }
                        ForEach(rows) { entry in
                            GradeRow(entry: entry, reason: summary.skipped[entry.id])
                                .accessibilityIdentifier("school.grade.row")
                        }
                    }
                } else if store.grades.isEmpty {
                    Section {
                        Button("添加第一条成绩") { editor = .add }
                        Button("加载示例成绩") {
                            action.perform { try await store.loadExampleGrades() }
                        }
                        .accessibilityIdentifier("gpa.examples")
                    } footer: {
                        Text("示例成绩均为虚构。成绩仅存于本机，无需登录。")
                    }
                } else {
                    Section("本机成绩 · \(store.grades.count) 条") {
                        ForEach(store.grades.reversed()) { entry in
                            Button { editor = .edit(entry) } label: {
                                GradeRow(entry: entry, reason: summary.skipped[entry.id])
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("grade.row")
                        }
                    }
                    Section {
                        Button("清空成绩", role: .destructive) { confirmClear = true }
                            .accessibilityIdentifier("gpa.clear")
                    }
                }
                Section("计算规则") {
                    Text("加权绩点 = 各门课程的学分与绩点乘积之和 ÷ 总学分。未填写或无效的学分、绩点将跳过。")
                    Text("重修覆盖按课程代码和学期取最近一次有效成绩。同学期重修或补考优先，缺少代码的课程分别计入。")
                }
                .font(.footnote).foregroundStyle(Color.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .browsingText()
        .navigationTitle(schoolMode ? "成绩查询" : "绩点计算")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !schoolMode {
                ToolbarItem(placement: .primaryAction) {
                    Button { editor = .add } label: { Label("添加成绩", systemImage: "plus") }
                        .disabled(store.local.problems[.grades] != nil)
                        .accessibilityIdentifier("gpa.add")
                }
            }
        }
        .sheet(item: $editor) { destination in
            switch destination {
            case .add: GradeEditorSheet(store: store).schoolPrivacyShield()
            case .edit(let entry): GradeEditorSheet(store: store, entry: entry).schoolPrivacyShield()
            }
        }
        .confirmationDialog("清空全部本机成绩？此操作无法撤销。", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空成绩", role: .destructive) { action.perform { try await store.clearGrades() } }
            Button("取消", role: .cancel) {}
        }
        .localAction(action)
        .onChange(of: store.school.scope) { source = .manual }
        .onChange(of: store.school.busy, initial: true) { loadRequestedGrades() }
        .schoolPrivacyShield()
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

    @ViewBuilder private func skipped(_ summary: GPACalculator.Summary) -> some View {
        if summary.skipped.isEmpty {
            Text("全部成绩均已计入").font(.subheadline).foregroundStyle(Color.secondary)
        } else {
            DisclosureGroup {
                ForEach(rows.filter { summary.skipped[$0.id] != nil }) { entry in
                    Button { editor = .edit(entry) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.name).foregroundStyle(Color.primary)
                            Text(summary.skipped[entry.id]?.title(credit: entry.credit, point: entry.point) ?? "")
                                .font(.subheadline)
                                .foregroundStyle(Color.secondary)
                        }
                        .multilineTextAlignment(.leading)
                    }
                    .disabled(schoolMode)
                }
            } label: {
                Text("\(summary.skipped.count) 条成绩未计入").font(.subheadline).foregroundStyle(Color.primary)
            }
            // Matches the chevrons of navigation rows.
            .tint(Color(uiColor: .tertiaryLabel))
            .accessibilityIdentifier("gpa.skipped")
        }
    }
}

/// Both results share one layout, so their headings, numbers and statistics line up.
private struct GradeSummaryCard: View {
    let summary: GPACalculator.Summary
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if size.isAccessibilitySize {
                all
                Divider()
                latest
            } else {
                HStack(alignment: .top, spacing: 20) {
                    all
                    Divider()
                    latest
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if summary.allAttempts != nil && summary.latestAttempt == nil {
                Notice("无法确定最近一次成绩，请检查同一课程的学期格式或重复记录。", font: .footnote)
            }
        }
        .padding(.vertical, 6)
        .separatorAtContentEdge()
        .accessibilityElement(children: .contain)
    }

    private var all: some View {
        metric("全部尝试 GPA", identifier: "gpa.all", result: summary.allAttempts)
    }

    private var latest: some View {
        metric("重修覆盖 GPA", identifier: "gpa.latest", result: summary.latestAttempt)
    }

    private func metric(_ title: String, identifier: String, result: GPACalculator.Result?) -> some View {
        let formatted = result?.gpa.formatted(.number.precision(.fractionLength(2)))
        return VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline).foregroundStyle(Color.secondary)
            Text(formatted ?? "—")
                .font(.title.weight(.semibold).monospacedDigit())
                .accessibilityLabel(Text("\(title)，\(formatted ?? "暂无结果")"))
                .accessibilityIdentifier(identifier)
            Text(statistics(result)).font(.footnote.monospacedDigit()).foregroundStyle(Color.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statistics(_ result: GPACalculator.Result?) -> String {
        if let result { return "\(result.count) 门 · \(result.credits.formatted(.number)) 学分" }
        return summary.allAttempts == nil ? "暂无有效成绩" : "无法确定"
    }
}

private struct GradeRow: View {
    let entry: LocalGradeEntry
    let reason: GPACalculator.SkipReason?
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let stacked = size.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).font(.body.weight(.medium))
                fact([entry.term, entry.code, entry.attemptType.title].filter { !$0.isEmpty }.joined(separator: " · "))
                if !entry.scoreText.isEmpty { fact("成绩 \(entry.scoreText)") }
                if let replacement = entry.replacementTerm, !replacement.isEmpty { fact("补重学期 \(replacement)") }
                if let reason {
                    Notice(reason.title(credit: entry.credit, point: entry.point), font: .footnote)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: stacked ? .leading : .trailing, spacing: 3) {
                Text(entry.point.isEmpty ? "未填绩点" : "\(entry.point) 绩点")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(entry.point.isEmpty ? Color.secondary : Color.primary)
                fact(entry.credit.isEmpty ? "未填学分" : "\(entry.credit) 学分")
            }
            .monospacedDigit()
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func fact(_ text: String) -> some View {
        Text(text).font(.footnote.monospacedDigit()).foregroundStyle(Color.secondary)
    }
}
