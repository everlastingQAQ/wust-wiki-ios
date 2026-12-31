import SwiftUI
import WikiContract
import WikiCore

struct CurriculaDirectoryView: View {
    let store: AppStore
    let catalog: CampusCatalog
    @State private var query = ""
    @State private var college = ""
    @State private var showCollections = false

    private var colleges: [String] {
        Set(catalog.native.curricula.records.map(\.college)).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    private var matches: (records: [PlanRecord], collections: [PlanCollection]) {
        var records: [PlanRecord] = []
        var collections: [PlanCollection] = []
        for result in catalog.search.results(in: .curricula, query: query) {
            switch result.destination {
            case .record(let record) where college.isEmpty || record.college == college:
                records.append(record)
            case .collection(let collection) where college.isEmpty:
                collections.append(collection)
            default:
                break
            }
        }
        return (records, collections)
    }

    var body: some View {
        let results = matches
        List {
            Section {
                Picker("学院", selection: $college) {
                    Text("全部学院").tag("")
                    ForEach(colleges, id: \.self) { name in Text(name).tag(name) }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("curricula.college")
                if !results.collections.isEmpty {
                    DisclosureGroup(isExpanded: $showCollections) {
                        ForEach(results.collections, id: \.url) { collection in
                            NavigationLink {
                                CurriculumDetailView(store: store, catalog: catalog, source: .collection(collection))
                            } label: {
                                DirectoryRow(title: collection.title, subtitle: "\(collection.schemes.count) 项方案")
                            }
                        }
                    } label: {
                        Text("全校合编方案 · \(results.collections.count) 份").foregroundStyle(Color.primary)
                    }
                    // Matches the chevrons of navigation rows.
                    .tint(Color(uiColor: .tertiaryLabel))
                }
            } footer: {
                Text("目录核对日期 \(catalog.native.curricula.checked)。历史方案仅供参考，请以学院现行要求为准。")
            }
            if !results.records.isEmpty {
                Section("专业方案 · \(results.records.count) 条") {
                    ForEach(results.records) { record in
                        NavigationLink {
                            CurriculumDetailView(store: store, catalog: catalog, source: .record(record))
                        } label: {
                            DirectoryRow(title: record.program,
                                         subtitle: "\(record.level) · \(record.college)" +
                                           (record.documents.isEmpty ? " · 暂无附件" : ""))
                        }
                        .accessibilityIdentifier("curriculum.\(record.id)")
                    }
                }
            } else if results.collections.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .listStyle(.insetGrouped)
        .browsingText()
        .navigationTitle("培养方案")
        .directorySearch($query, prompt: "搜索专业、学院或版本")
        .onChange(of: query) { _, newValue in showCollections = !newValue.isEmpty }
    }
}

struct CurriculumDetailView: View {
    enum Source {
        case record(PlanRecord)
        case collection(PlanCollection)
    }

    let store: AppStore
    let catalog: CampusCatalog
    let source: Source
    @State private var reading: CurriculumReading?
    @State private var failed = false

    var body: some View {
        List {
            switch source {
            case .record(let record):
                recordSections(record)
            case .collection(let collection):
                collectionSections(collection)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("方案详情")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $reading) { file in
            if file.url.pathExtension == "pdf" {
                PDFReaderSheet(file: file)
            } else {
                OfficeReaderSheet(file: file)
            }
        }
        .alert("暂时无法打开文件", isPresented: $failed) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请检查网络和可用空间。文件校验失败时，请重新下载。")
        }
    }

    @ViewBuilder private func recordSections(_ record: PlanRecord) -> some View {
        Section {
            DirectoryRow(title: record.program, subtitle: "\(record.level) · \(record.college)")
            if record.documents.isEmpty { DirectoryBadge(title: "暂无附件", tint: .secondary) }
            DirectoryField(label: "归档状态", text: record.status)
            if !record.note.isEmpty { Text(record.note).font(.subheadline) }
        }
        ForEach(record.documents, id: \.url) { doc in
            Section {
                Text(doc.title).font(.headline)
                DirectoryField(label: "版本", text: doc.version)
                DirectoryField(label: "资料来源", text: doc.provenance)
                if !doc.note.isEmpty && doc.note != record.note {
                    Text(doc.note).font(.subheadline).foregroundStyle(Color.secondary)
                }
                if doc.format == "网页" {
                    WebsiteLink(title: "在网页查看", address: doc.url)
                } else if let spec = try? CurriculumDownloadSpec(document: doc, manifest: catalog.manifest) {
                    attachment(spec, title: doc.title, page: doc.page)
                } else {
                    Text("文件信息不完整，暂不可下载。").foregroundStyle(Color.secondary)
                }
                referenceLinks(doc.sources.filter { !record.sources.contains($0) })
            }
        }
        if !record.sources.isEmpty {
            Section("参考来源") { referenceLinks(record.sources) }
        }
    }

    @ViewBuilder private func collectionSections(_ collection: PlanCollection) -> some View {
        let spec = try? CurriculumDownloadSpec(collection: collection, manifest: catalog.manifest)
        Section {
            Text(collection.title).font(.headline)
            DirectoryField(label: "版本", text: collection.version)
            Text(collection.note).font(.subheadline)
            if let spec {
                attachment(spec, title: collection.title, page: nil)
            } else {
                Text("文件信息不完整，暂不可下载。").foregroundStyle(Color.secondary)
            }
            referenceLinks(collection.sources)
        }
        if let spec {
            Section("方案目录 · \(collection.schemes.count) 项") {
                ForEach(collection.schemes, id: \.pdfPage) { scheme in
                    let cached = isSaved(spec)
                    Button {
                        open(spec, title: scheme.program, page: scheme.pdfPage, download: !cached)
                    } label: {
                        DirectoryRow(title: scheme.program,
                                     subtitle: "PDF 第 \(scheme.pdfPage) 页 · " +
                                       (cached ? "离线阅读" : "下载整册 \(fileSize(spec.bytes))"))
                    }
                    .disabled(!store.opening.isEmpty)
                }
            }
        }
    }

    private func referenceLinks(_ urls: [String]) -> some View {
        ForEach(urls.indices, id: \.self) { i in
            WebsiteLink(title: "来源 \(i + 1)", address: urls[i])
        }
    }

    private func isSaved(_ spec: CurriculumDownloadSpec) -> Bool {
        store.saved.contains { $0.id == spec.id }
    }

    private func attachment(_ spec: CurriculumDownloadSpec, title: String, page: Int?) -> some View {
        let saved = isSaved(spec)
        return VStack(alignment: .leading, spacing: 10) {
            Text("\(spec.fileExtension.uppercased()) · \(fileSize(spec.bytes))")
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
            if store.opening.contains(spec.id) {
                ProgressView(saved ? "正在校验…" : "正在下载并校验…")
            } else {
                Button {
                    open(spec, title: title, page: page, download: !saved)
                } label: {
                    Text(saved ? "离线打开" : "下载并打开").wideButtonLabel()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!store.opening.isEmpty)
            }
        }
        .padding(.vertical, 4)
        .separatorAtContentEdge()
    }

    private func open(_ spec: CurriculumDownloadSpec, title: String, page: Int?, download: Bool) {
        Task {
            do {
                let url = try await store.open(spec, allowDownload: download)
                reading = CurriculumReading(title: title, url: url, pdfPage: page)
            } catch {
                failed = true
            }
        }
    }
}
