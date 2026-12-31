import SwiftUI
import WikiCore

extension AppStore {
    var storageSummary: String {
        if storageUnavailable { return "暂时无法读取文件" }
        let bytes = saved.reduce(Int64(0)) { $0 + $1.bytes }
        return "\(saved.count) 个文件 · \(fileSize(bytes))"
    }
}

struct SavedCurriculaView: View {
    let store: AppStore
    @State private var confirmClear = false
    @State private var reading: CurriculumReading?
    @State private var failed = false

    var body: some View {
        List {
            Section {
                Text(store.storageSummary).font(.headline)
            } footer: {
                Text("已校验的文件仅保存在本机，不含在设备备份中。删除后需要重新下载。")
            }
            if store.storageUnavailable {
                Button("重新读取") { Task { await store.refreshSaved() } }
            } else if store.saved.isEmpty {
                ContentUnavailableView("暂无离线文件", systemImage: "folder",
                                       description: Text("在校园的培养方案目录中下载文件。"))
            } else {
                Section("已下载") {
                    ForEach(store.saved) { item in
                        fileRow(item)
                            .swipeActions {
                                Button("删除", role: .destructive) { remove(item.id) }
                                    .disabled(store.opening.contains(item.id))
                            }
                    }
                }
                Button("清空全部文件", role: .destructive) { confirmClear = true }
                    .disabled(!store.opening.isEmpty)
                    .confirmationDialog("清空全部离线培养方案？", isPresented: $confirmClear,
                                        titleVisibility: .visible) {
                        Button("清空", role: .destructive) { remove(nil) }
                        Button("取消", role: .cancel) {}
                    }
            }
        }
        .wikiListCanvas()
        .browsingText()
        .navigationTitle("已下载的培养方案")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.refreshSaved() }
        .sheet(item: $reading) { file in
            if file.url.pathExtension == "pdf" {
                PDFReaderSheet(file: file)
            } else {
                OfficeReaderSheet(file: file)
            }
        }
        .alert("文件操作失败", isPresented: $failed) {
            Button("好", role: .cancel) {}
        } message: {
            Text("文件可能已损坏或被删除，请返回目录重新下载。")
        }
    }

    @ViewBuilder private func fileRow(_ item: SavedCurriculum) -> some View {
        if let catalog = store.catalog,
           let spec = try? CurriculumDownloadSpec(storedFilename: item.id, manifest: catalog.manifest),
           let entry = catalog.manifest[spec.url.lastPathComponent] {
            // The Chinese path is a human-readable label only.
            let title = entry.path.split(separator: "/").last.map(String.init) ?? spec.url.lastPathComponent
            Button {
                Task {
                    do {
                        let url = try await store.open(spec, allowDownload: false)
                        reading = CurriculumReading(title: title, url: url, pdfPage: nil)
                    } catch {
                        failed = true
                    }
                }
            } label: {
                DirectoryRow(title: title, subtitle: fileSize(item.bytes), icon: EntryIcon("doc.text.fill", .jade))
            }
            .disabled(!store.opening.isEmpty)
        } else {
            DirectoryRow(title: "旧版目录文件", subtitle: fileSize(item.bytes), icon: EntryIcon("doc.fill", .gray))
        }
    }

    private func remove(_ id: String?) {
        Task {
            do {
                if let id { try await store.storage.remove(id) }
                else { try await store.storage.removeAll() }
            } catch {
                failed = true
            }
            await store.refreshSaved()
        }
    }
}
