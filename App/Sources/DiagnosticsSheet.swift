import SwiftUI
import UIKit
import WikiContract
import WikiCore

struct DiagnosticsSheet: View {
    let store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var filter: DiagnosticsEntry.Outcome?
    @State private var report = ""
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("结果", selection: $filter) {
                        Text("全部").tag(DiagnosticsEntry.Outcome?.none)
                        Text("成功").tag(DiagnosticsEntry.Outcome.success as DiagnosticsEntry.Outcome?)
                        Text("待处理").tag(DiagnosticsEntry.Outcome.pending as DiagnosticsEntry.Outcome?)
                        Text("失败").tag(DiagnosticsEntry.Outcome.failure as DiagnosticsEntry.Outcome?)
                    }
                    .accessibilityIdentifier("diagnostics.filter")
                    if report.isEmpty {
                        Text("暂无记录").foregroundStyle(Palette.ink2)
                            .accessibilityIdentifier("diagnostics.empty")
                    } else {
                        Text(report).font(.caption.monospaced())
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("diagnostics.report")
                    }
                } footer: {
                    Text("仅显示最近 200 条本地记录。教务登录记录包含步骤代码、主机数和允许的 Cookie 名称，不含 Cookie 值。教务同步记录包含随机编号、步骤、原因代码和有无标记，不含学期、课程数、成绩和网页内容。分享前请先检查内容。")
                }
                Section {
                    Button {
                        UIPasteboard.general.string = report
                        copied = true
                    } label: {
                        Label(copied ? "已复制" : "复制诊断文本", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .accessibilityIdentifier("diagnostics.copy")
                    ShareLink("分享诊断文本", item: report)
                        .accessibilityIdentifier("diagnostics.share")
                }
                .disabled(report.isEmpty)
                Section {
                    Button("清空全部记录", role: .destructive) {
                        Task {
                            await store.diagnostics.clear()
                            report = ""
                            copied = false
                        }
                    }
                    .accessibilityIdentifier("diagnostics.clear")
                }
            }
            .task(id: filter) {
                let text = await store.diagnostics.report(outcome: filter)
                guard !Task.isCancelled else { return }
                report = text
                copied = false
            }
            .navigationTitle("帮助与诊断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("diagnostics.done")
                }
            }
        }
    }
}
