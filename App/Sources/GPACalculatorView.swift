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
    var title: String {
        switch self {
        case .invalidCredit: "学分须为正数"
        case .invalidPoint: "绩点须为非负数"
        case .invalidCreditAndPoint: "学分和绩点均无效"
        }
    }
}

struct GPACalculatorView: View {
    let store: AppStore
    @State private var editor: Editor?
    @State private var action = LocalAction()
    @State private var confirmClear = false
    @State private var schoolMode = false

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
                Label("教务会话已过期，请在“我的”中重新登录。", systemImage: "lock")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if store.school.scope != nil {
                Section {
                    Picker("成绩来源", selection: $schoolMode) {
                        Text("手动成绩").tag(false)
                        Text("教务同步成绩").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("gpa.source")
                    if schoolMode {
                        Button {
                            Task { await store.refreshSchoolGrades() }
                        } label: {
                            Label("刷新教务成绩", systemImage: "arrow.clockwise")
                        }
                        .disabled(store.school.busy)
                        if store.school.busy { ProgressView() }
                        if let failure = store.school.failure {
                            Text(failure.schoolMessage).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    if schoolMode { Text("教务成绩只读，仅在本次运行中保留。两种来源分别试算，不会重复计入。") }
                }
            }
            if !schoolMode && store.local.problems[.grades] != nil {
                Label("本机成绩暂时无法读取。请返回“我的”查看数据状态。", systemImage: "exclamationmark.triangle")
            } else if schoolMode && store.school.grades == nil {
                Text("尚未获取成绩，轻点刷新后查看。").foregroundStyle(.secondary)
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
                        if rows.isEmpty { Text("教务系统暂无成绩").foregroundStyle(.secondary) }
                        ForEach(rows) { entry in
                            GradeRow(entry: entry, reason: summary.skipped[entry.id])
                                .accessibilityIdentifier("school.grade.row")
                        }
                    }
                } else if store.grades.isEmpty {
                    Section {
                        Button { editor = .add } label: {
                            Label("添加第一条成绩", systemImage: "plus")
                        }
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
                    Text("最近一次按课程代码和学期取最新有效成绩。同学期重修或补考优先，缺少代码的课程分别计入。")
                }
                .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("绩点试算")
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
        .onChange(of: store.school.scope) { schoolMode = false }
        .schoolPrivacyShield()
    }

    @ViewBuilder private func skipped(_ summary: GPACalculator.Summary) -> some View {
        if summary.skipped.isEmpty {
            Text("跳过 0 条成绩").font(.subheadline).foregroundStyle(.secondary)
        } else {
            DisclosureGroup("跳过 \(summary.skipped.count) 条成绩") {
                ForEach(rows.filter { summary.skipped[$0.id] != nil }) { entry in
                    Button { editor = .edit(entry) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.name).font(.body)
                            Text(summary.skipped[entry.id]?.title ?? "").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(schoolMode)
                }
            }
            .accessibilityIdentifier("gpa.skipped")
        }
    }
}

private struct GradeSummaryCard: View {
    let summary: GPACalculator.Summary
    @Environment(\.dynamicTypeSize) private var size

    private struct Metric {
        let title, identifier: String
        let result: GPACalculator.Result?
    }

    var body: some View {
        let all = Metric(title: "全部尝试 GPA", identifier: "gpa.all", result: summary.allAttempts)
        let latest = Metric(title: "最近一次（重修覆盖）GPA", identifier: "gpa.latest", result: summary.latestAttempt)
        VStack(alignment: .leading, spacing: 14) {
            if size.isAccessibilitySize {
                column(all)
                Divider()
                column(latest)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 9) {
                    GridRow(alignment: .top) {
                        heading(all.title)
                        heading(latest.title)
                    }
                    GridRow(alignment: .firstTextBaseline) {
                        value(all)
                        value(latest)
                    }
                    GridRow(alignment: .top) {
                        statistics(all.result)
                        statistics(latest.result)
                    }
                }
            }
            if summary.allAttempts != nil && summary.latestAttempt == nil {
                Label("无法确定最近一次成绩，请检查同一课程的学期格式或重复记录。", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }

    private func column(_ metric: Metric) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(metric.title)
            value(metric)
            statistics(metric.result)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func value(_ metric: Metric) -> some View {
        let formatted = metric.result?.gpa.formatted(.number.precision(.fractionLength(2)))
        return Text(formatted ?? "—")
            .font(.largeTitle.bold().monospacedDigit())
            .accessibilityLabel(Text("\(metric.title)，\(formatted ?? "暂无结果")"))
            .accessibilityIdentifier(metric.identifier)
    }

    private func statistics(_ result: GPACalculator.Result?) -> some View {
        let ambiguous = result == nil && summary.allAttempts != nil
        let credits = result?.credits.formatted(.number) ?? (ambiguous ? "—" : "0")
        return VStack(alignment: .leading, spacing: 3) {
            Text(ambiguous ? "无法确定" : "有效课程 \(result?.count ?? 0) 门")
            Text("总学分 \(credits)")
        }
        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
    }
}

private struct GradeRow: View {
    let entry: LocalGradeEntry
    let reason: GPACalculator.SkipReason?
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.name).font(.headline)
                Text([entry.term, entry.code, entry.attemptType.title].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(.secondary)
                if !entry.scoreText.isEmpty {
                    Text("成绩 \(entry.scoreText)").font(.footnote.monospacedDigit())
                }
                if let replacement = entry.replacementTerm, !replacement.isEmpty {
                    Text("补重学期 \(replacement)").font(.footnote).foregroundStyle(.secondary)
                }
                if let reason {
                    Label(reason.title, systemImage: "exclamationmark.triangle").font(.footnote)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: size.isAccessibilitySize ? .leading : .trailing, spacing: 5) {
                Text(entry.point.isEmpty ? "未填绩点" : "\(entry.point) 绩点").font(.subheadline.weight(.semibold))
                Text(entry.credit.isEmpty ? "未填学分" : "\(entry.credit) 学分").font(.footnote).foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .padding(.vertical, 4)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
