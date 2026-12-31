import SwiftUI
import WikiContract
import WikiCore

struct GradeEditorSheet: View {
    let store: AppStore
    let entry: LocalGradeEntry?
    @Environment(\.dismiss) private var dismiss

    @State private var draft: Draft
    @State private var confirmDelete = false
    @State private var confirmClear = false
    @State private var action = LocalAction()

    private struct Draft {
        var term, code, name, credit, point, score, note, replaced: String
        var kind: GradeAttemptType
        var normalizedCredit: String { credit.replacingOccurrences(of: ",", with: ".") }
        var normalizedPoint: String { point.replacingOccurrences(of: ",", with: ".") }

        init(_ entry: LocalGradeEntry?, currentTerm: String) {
            term = entry?.term ?? currentTerm
            code = entry?.code ?? ""
            name = entry?.name ?? ""
            credit = entry?.credit ?? ""
            point = entry?.point ?? ""
            score = entry?.scoreText ?? ""
            note = entry?.note ?? ""
            replaced = entry?.replacementTerm ?? ""
            kind = entry?.attemptType ?? .regular
        }
    }

    init(store: AppStore, entry: LocalGradeEntry? = nil) {
        self.store = store
        self.entry = entry
        _draft = State(initialValue: Draft(entry, currentTerm: store.termId))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("课程名称", text: $draft.name).accessibilityIdentifier("grade.name")
                    TextField("课程代码", text: $draft.code)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("grade.code")
                    LabeledContent("学期") {
                        TextField("2026-2027-1", text: $draft.term)
                            .multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("grade.term")
                    }
                    // Decides which attempt is the latest, so an imported value stays visible and editable.
                    if entry?.replacementTerm?.isEmpty == false {
                        LabeledContent("补重学期") {
                            TextField("可选", text: $draft.replaced)
                                .multilineTextAlignment(.trailing)
                                .accessibilityIdentifier("grade.replacementTerm")
                        }
                    }
                } footer: {
                    Text("请按 2026-2027-1 的格式填写学期。重修、补考请与原课程使用相同代码。")
                }
                Section {
                    TextField("学分", text: $draft.credit)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("grade.credit")
                    TextField("绩点", text: $draft.point)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("grade.point")
                    TextField("成绩，如 85 或合格", text: $draft.score)
                    Picker("考试类型", selection: $draft.kind) {
                        ForEach(GradeAttemptType.allCases, id: \.self) { type in
                            Text(type.title).tag(type)
                        }
                    }
                    if let reason = GPACalculator.skipReason(credit: draft.normalizedCredit, point: draft.normalizedPoint) {
                        Notice("\(reason.title(credit: draft.credit, point: draft.point))，可保存，试算时跳过。",
                               symbol: "info.circle.fill", tint: Palette.ink2, font: .footnote)
                    }
                } header: {
                    Text("成绩与绩点")
                } footer: {
                    Text("试算只使用填写的绩点，不会将分数自动换算为绩点。")
                }
                Section("备注") {
                    TextField("可选", text: $draft.note, axis: .vertical).lineLimit(2...6)
                }
                if entry != nil {
                    Section {
                        Button("删除成绩", role: .destructive) { confirmDelete = true }
                            .accessibilityIdentifier("grade.delete")
                        Button("清空全部本机成绩", role: .destructive) { confirmClear = true }
                            .accessibilityIdentifier("gpa.clear")
                            .confirmationDialog("清空全部本机成绩？此操作无法撤销。", isPresented: $confirmClear,
                                                titleVisibility: .visible) {
                                Button("清空成绩", role: .destructive) {
                                    action.perform {
                                        try await store.clearGrades()
                                        dismiss()
                                    }
                                }
                                Button("取消", role: .cancel) {}
                            }
                    }
                }
            }
            .navigationTitle(entry == nil ? "添加成绩" : "编辑成绩")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save)
                        .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("grade.save")
                }
            }
            .confirmationDialog("删除这条成绩？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除成绩", role: .destructive) {
                    if let entry {
                        action.perform {
                            try await store.deleteGrade(entry.id)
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

    private func save() {
        let replaced = draft.replaced.trimmingCharacters(in: .whitespacesAndNewlines)
        let grade = LocalGradeEntry(id: entry?.id ?? UUID(), term: draft.term.trimmingCharacters(in: .whitespacesAndNewlines),
                                    code: draft.code.trimmingCharacters(in: .whitespacesAndNewlines),
                                    name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                    credit: draft.normalizedCredit, point: draft.normalizedPoint,
                                    attemptType: draft.kind, scoreText: draft.score, note: draft.note,
                                    replacementTerm: replaced.isEmpty ? nil : replaced)
        action.perform {
            try await store.saveGrade(grade)
            dismiss()
        }
    }
}
