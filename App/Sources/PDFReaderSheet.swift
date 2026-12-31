import PDFKit
import QuickLook
import SwiftUI

struct CurriculumReading: Identifiable {
    let title: String
    let url: URL
    let pdfPage: Int?
    var id: URL { url }

    func pageIndex(pageCount: Int) -> Int? {
        guard let pdfPage, pdfPage > 0, pdfPage <= pageCount else { return nil }
        return pdfPage - 1
    }
}

struct PDFReaderSheet: View {
    let file: CurriculumReading
    @State private var document: PDFDocument?
    @State private var loaded = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let document, document.pageCount > 0 {
                    NativePDFView(document: document, pageIndex: file.pageIndex(pageCount: document.pageCount))
                } else if loaded {
                    ContentUnavailableView("此 PDF 无法预览", systemImage: "doc.badge.ellipsis",
                                           description: Text("可通过分享菜单在其他阅读器中打开。"))
                } else {
                    ProgressView("正在打开…")
                }
            }
            .navigationTitle(file.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { ShareLink(item: file.url) }
            }
            .task {
                document = PDFDocument(url: file.url)
                loaded = true
            }
        }
    }
}

private struct NativePDFView: UIViewRepresentable {
    let document: PDFDocument
    let pageIndex: Int?

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.autoScales = true
        view.document = document
        if let pageIndex {
            // SwiftUI gives a newly created PDFView its bounds after makeUIView.
            DispatchQueue.main.async { [weak view] in
                guard let view, let page = view.document?.page(at: pageIndex) else { return }
                view.layoutIfNeeded()
                view.go(to: page)
            }
        }
        return view
    }

    // The initial jump belongs to creation. Preserve the reader's page and zoom on updates.
    func updateUIView(_ uiView: PDFView, context: Context) {}
}

struct OfficeReaderSheet: View {
    let file: CurriculumReading
    @State private var preview: URL?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "doc.text").font(.largeTitle).foregroundStyle(.tint)
                Text(file.title).font(.headline).multilineTextAlignment(.center)
                Label("已校验 · 可离线", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                Button("快速查看") { preview = file.url }.buttonStyle(.borderedProminent).tint(Palette.tintFill)
                ShareLink("分享或用其他应用打开", item: file.url)
            }
            .padding()
            .navigationTitle("文档预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
            }
            .quickLookPreview($preview)
        }
    }
}
