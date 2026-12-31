import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WikiContract
import WikiCore

struct ScheduleImportExportSheet: View {
    enum Mode { case importSchedule, exportSchedule }

    let store: AppStore
    let campus: Campus
    let mode: Mode
    @Environment(\.dismiss) private var dismiss
    @State private var selectingFile = false
    @State private var pasted = ""
    /// Kept while a preview is open, so that it can be repeated after the timetable changes.
    @State private var source: Data?
    @State private var busy = false
    @State private var message: String?
    @State private var preview: ScheduleImportPreview?
    @State private var export: ScheduleExportFile?
    @State private var copied = false
    @State private var action = LocalAction()

    var body: some View {
        NavigationStack {
            Form {
                if let message {
                    Section {
                        Notice(message).accessibilityIdentifier("transfer.error")
                    }
                }
                if busy {
                    ProgressView(mode == .importSchedule ? "正在检查文件" : "正在准备课表")
                } else if mode == .exportSchedule {
                    exportOptions
                } else if let preview {
                    previewSections(preview)
                } else {
                    importOptions
                }
            }
            .navigationTitle(mode == .importSchedule ? "导入课表" : "导出课表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(mode == .importSchedule ? "取消" : "完成") { dismiss() }
                }
            }
            .fileImporter(isPresented: $selectingFile, allowedContentTypes: [.json]) { result in
                Task { @MainActor in
                    switch result {
                    case .success(let url): await makePreview(file: url)
                    case .failure: message = "无法读取所选文件，请重新选择。"
                    }
                }
            }
            .task {
                if mode == .exportSchedule, export == nil { await prepareExport() }
            }
            .interactiveDismissDisabled(action.running)
            .localAction(action)
        }
    }

    @ViewBuilder private var importOptions: some View {
        Section {
            Button("选择 JSON 文件") { selectingFile = true }
                .accessibilityIdentifier("transfer.file")
        } footer: {
            Text("支持原生 v1 课表和武科大网页课表快照。最多 2,000 门、2,000,000 字节。请勿粘贴账号、密码或登录凭据。")
        }
        Section("或粘贴 JSON 文本") {
            TextEditor(text: $pasted)
                .font(.footnote.monospaced())
                .frame(minHeight: 140)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel("课表 JSON 文本")
                .accessibilityIdentifier("transfer.json")
                .onChange(of: pasted) { _, value in
                    if value.utf8.count > ScheduleImportEngine.maxBytes {
                        pasted = ""
                        message = "文本超过 2,000,000 字节，已清空。"
                    }
                }
            Button("预览导入") { Task { await makePreview() } }
                .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("transfer.preview")
        }
    }

    @ViewBuilder private func previewSections(_ result: ScheduleImportPreview) -> some View {
        let current = store.isCurrent(result)
        if !current {
            Section {
                Notice("预览后课表或学期有变化，请重新预览再导入。").accessibilityIdentifier("transfer.stale")
                Button("重新预览") { Task { await makePreview(again: true) } }.disabled(source == nil)
            }
        }
        Section {
            if let source = result.sourceTerm, source != result.targetTerm {
                LabeledContent("原学期", value: termTitle(source))
            }
            LabeledContent("导入学期", value: termTitle(result.targetTerm))
            LabeledContent("新增课程", value: String(result.newCount))
            LabeledContent("跳过重复", value: String(result.duplicateCount))
            LabeledContent("时间冲突", value: String(result.conflictCount))
            LabeledContent("时间待确认", value: String(result.unconfirmedCount))
            Button("确认导入 \(result.newCount) 门课程") {
                action.perform {
                    try await store.applyImport(result)
                    dismiss()
                }
            }
            .disabled(result.newCount == 0 || !current)
            .accessibilityIdentifier("transfer.apply")
            Button("重新选择") {
                preview = nil
                source = nil
            }
        } header: {
            Text("导入预览")
        } footer: {
            Text("时间冲突包括与教务课表重叠的课程。已有课程会保留。时间冲突和待确认的课程也会添加，导入后可逐项编辑。")
        }
        if !result.courses.isEmpty {
            Section("新增课程") {
                ForEach(result.courses) { course in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(course.name).font(.body.weight(.medium))
                        Text([course.dayTitle, course.sectionsText, course.weeksRaw]
                            .filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(Palette.ink2)
                        if course.needsConfirmation {
                            Notice("时间待确认", symbol: "calendar.badge.exclamationmark", font: .footnote)
                        }
                        if result.conflictingIDs.contains(course.id) { Notice("时间冲突", font: .footnote) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var exportOptions: some View {
        if let export {
            // The file and its description come from the same snapshot.
            Section {
                LabeledContent("学期", value: termTitle(export.bundle.termId))
                LabeledContent("校区", value: export.bundle.campus.title)
                LabeledContent("手动与导入课程", value: "\(export.bundle.courses.count) 门")
            } footer: {
                Text("不包含教务同步课程。")
            }
        }
        Section {
            if let export, isOutdated(export.bundle) {
                Notice("学期或课程已变化，这份文件不再是当前课表。").accessibilityIdentifier("transfer.stale")
                Button("重新生成") { Task { await prepareExport() } }
                    .accessibilityIdentifier("transfer.regenerate")
            } else if let export {
                ShareLink(item: export.url) {
                    Label("分享 JSON 文件", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("transfer.share")
                Button {
                    UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: export.text]],
                                                  options: [.localOnly: true])
                    copied = true
                } label: {
                    Label(copied ? "已复制到本机" : "复制 JSON", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .accessibilityIdentifier("transfer.copy")
            }
        } footer: {
            Text("原生 v1 文件包含本学期课程、教师、地点和备注。请先核对内容，再选择接收方。成绩和教学周设置不会导出。")
        }
    }

    private func isOutdated(_ bundle: ScheduleExportBundle) -> Bool {
        bundle.termId != store.termId || bundle.campus != campus || bundle.courses != store.manualCourses
    }

    private func makePreview(file: URL? = nil, again: Bool = false) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        message = nil
        do {
            let data: Data
            if let file {
                data = try await Task.detached(priority: .userInitiated) { try ScheduleFiles.read(file) }.value
            } else if again, let source {
                data = source
            } else {
                data = Data(pasted.utf8)
            }
            preview = try await store.importPreview(data, campus: campus)
            source = data
            pasted = ""
        } catch {
            message = failureMessage(error)
            if (error as? ScheduleImportEngine.Failure) == .credentials { pasted = "" }
            await store.log(.importSchedule, .failure)
        }
    }

    private func prepareExport() async {
        guard !busy else { return }
        busy = true
        message = nil
        copied = false
        defer { busy = false }
        let bundle = ScheduleExportBundle(exportedAtISO8601: ISO8601DateFormatter().string(from: store.now),
                                          termId: store.termId, campus: campus, courses: store.manualCourses)
        do {
            export = try await Task.detached(priority: .userInitiated) { try ScheduleExportFile(bundle) }.value
            await store.log(.exportSchedule)
        } catch {
            message = failureMessage(error)
            await store.log(.exportSchedule, .failure)
        }
    }

    private func failureMessage(_ error: Error) -> String {
        switch error as? ScheduleImportEngine.Failure {
        case .tooLarge: "文件超过 2,000,000 字节，请减小文件后重试。"
        case .tooManyLessons: "课程超过 2,000 门，请分批处理。"
        case .unsupportedProvider: "仅支持武科大网页课表快照。"
        case .unsupportedVersion: "暂不支持这个版本的课表，请使用 v1 文件。"
        case .credentials: "文件含有账号或登录凭据，已拒绝导入。请仅导出课表数据。"
        case .schoolRows: "文件含有教务同步课程，已拒绝导入。教务课表请登录后同步。"
        case .invalidFile: "无法识别课表，请检查 JSON 格式、课程名称和星期。"
        case nil: "文件读写失败，请检查文件和本机存储空间。"
        }
    }
}
