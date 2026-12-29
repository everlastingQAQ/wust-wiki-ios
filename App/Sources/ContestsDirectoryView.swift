import SwiftUI
import WikiContract
import WikiCore

struct ContestsDirectoryView: View {
    let catalog: CampusCatalog
    @State private var year = "2025"
    @State private var query = ""

    private var entries: [ContestListing] {
        catalog.search.results(in: .contests, query: query).compactMap { result in
            guard case .contest(let listing) = result.destination, listing.year == year else { return nil }
            return listing
        }
    }

    var body: some View {
        let matches = entries
        List {
            Section {
                Picker("目录年份", selection: $year) {
                    ForEach(["2025", "2024"], id: \.self) { value in Text(value).tag(value) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("contests.year")
                if let guide = catalog.guides.guides.first(where: { $0.route == "/study/contest" }) {
                    NavigationLink("分类依据与报名说明") { GuideReaderView(guide: guide) }
                }
            } footer: {
                Text("\(year) 年 · \(matches.count) 项竞赛")
                    .accessibilityIdentifier("contests.count.\(year)")
            }
            Section {
                if matches.isEmpty { ContentUnavailableView.search(text: query) }
                ForEach(matches) { entry in
                    NavigationLink {
                        ContestDetailView(listing: entry)
                    } label: {
                        ContestLabel(entry: entry)
                    }
                    .accessibilityIdentifier("contest.\(entry.id)")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("竞赛目录")
        .directorySearch($query, prompt: "搜索竞赛、级别或组织单位")
    }
}

private struct ContestLabel: View {
    let entry: ContestListing
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let contest = entry.contest
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
        VStack(alignment: .leading, spacing: 8) {
            layout {
                DirectoryBadge(title: contest.level)
                if contest.ranked {
                    Label("榜单赛事", systemImage: "rosette")
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                Text("\(entry.year) · 第 \(contest.id) 项").font(.caption).foregroundStyle(.secondary)
            }
            Text(contest.name).font(.body.weight(.medium))
            Text(contest.organizers.joined(separator: "、"))
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

struct ContestDetailView: View {
    let listing: ContestListing

    var body: some View {
        let contest = listing.contest
        List {
            Section {
                ContestLabel(entry: listing)
                DirectoryField(label: "主办单位", text: contest.host)
                DirectoryField(label: "参赛对象", text: contest.audience ?? "")
                DirectoryField(label: "入选榜单", text: contest.ranked ? "是" : "否")
            }
            Section("目录位置") {
                DirectoryField(label: "印刷页码", text: "\(contest.printedPage)")
                DirectoryField(label: "PDF 页码", text: "\(contest.pdfPage)")
                WebsiteLink(title: "查看竞赛目录原文", address: "https://wiki.wustacm.com/study/contest")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("竞赛详情")
        .navigationBarTitleDisplayMode(.inline)
    }
}
