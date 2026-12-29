import SwiftUI
import WikiContract
import WikiCore

struct CampusView: View {
    let store: AppStore
    @State private var query = ""

    var body: some View {
        Group {
            if let catalog = store.catalog {
                List {
                    if CampusSearchEngine.normalize(query).isEmpty {
                        CampusHub(store: store, catalog: catalog)
                    } else {
                        let groups = catalog.search.search(query)
                        if groups.isEmpty {
                            ContentUnavailableView.search(text: query)
                                .listRowBackground(Color.clear)
                        }
                        ForEach(groups) { group in
                            Section("\(group.id.title) · \(group.results.count)") {
                                ForEach(group.results) { item in
                                    CampusResultRow(store: store, catalog: catalog, item: item)
                                        .accessibilityIdentifier("campus.result.\(item.id)")
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .directorySearch($query, prompt: "搜索手册、专业、竞赛与地点")
                .onChange(of: query) { _, value in
                    if !value.isEmpty { Task { await store.log(.search) } }
                }
            } else {
                ContentUnavailableView("校园资料加载失败", systemImage: "books.vertical",
                                       description: Text("请检查安装包是否完整。"))
            }
        }
        .navigationTitle("校园")
    }
}

private extension CampusSection {
    var title: String {
        switch self {
        case .guides: "校园手册"
        case .navigation: "武科大导航"
        case .curricula: "培养方案"
        case .contests: "竞赛目录"
        case .majors: "本科专业"
        case .places: "校区与地点"
        case .coder: "俱乐部与校友博客"
        }
    }
}

private struct CampusHub: View {
    let store: AppStore
    let catalog: CampusCatalog

    var body: some View {
        Section("校园服务") {
            NavigationLink {
                GuidesListView(catalog: catalog)
            } label: {
                DirectoryRow(title: "校园手册", subtitle: "入学、住宿与生活指南 · 可离线", symbol: "book.closed.fill")
            }
            .accessibilityIdentifier("campus.guides")
            NavigationLink {
                NavigationDirectoryView(store: store, catalog: catalog)
            } label: {
                DirectoryRow(title: "武科大导航", subtitle: "教务、图书馆与常用网站", symbol: "safari.fill", tint: .teal)
            }
            .accessibilityIdentifier("campus.navigation")
        }
        Section("学习与发展") {
            NavigationLink {
                CurriculaDirectoryView(store: store, catalog: catalog)
            } label: {
                DirectoryRow(title: "培养方案", subtitle: "按学院和专业查找，下载后可离线",
                             symbol: "doc.text.fill", tint: .indigo)
            }
            .accessibilityIdentifier("campus.curricula")
            NavigationLink {
                ContestsDirectoryView(catalog: catalog)
            } label: {
                DirectoryRow(title: "竞赛目录", subtitle: "2025 年与 2024 年认定赛事", symbol: "trophy.fill", tint: .orange)
            }
            .accessibilityIdentifier("campus.contests")
            NavigationLink {
                MajorsDirectoryView(catalog: catalog)
            } label: {
                DirectoryRow(title: "本科专业", subtitle: "学院、专业与教学楼", symbol: "graduationcap.fill", tint: .blue)
            }
            .accessibilityIdentifier("campus.majors")
        }
        Section("校园生活") {
            NavigationLink {
                PlacesView(catalog: catalog)
            } label: {
                DirectoryRow(title: "校区与地点", subtitle: "校园、交通与周边去处", symbol: "map.fill", tint: .green)
            }
            .accessibilityIdentifier("campus.places")
            NavigationLink {
                FoodDirectoryView(store: store, catalog: catalog)
            } label: {
                DirectoryRow(title: "食堂美食", subtitle: "在线浏览档口与菜品", symbol: "fork.knife", tint: .orange)
            }
            .accessibilityIdentifier("campus.food")
            NavigationLink {
                CoderDirectoryView(catalog: catalog)
            } label: {
                DirectoryRow(title: "俱乐部与校友博客", subtitle: "认识校园社团与创作者",
                             symbol: "person.2.fill", tint: .purple)
            }
            .accessibilityIdentifier("campus.coder")
        }
    }
}

private struct CampusResultRow: View {
    let store: AppStore
    let catalog: CampusCatalog
    let item: CampusSearchResult

    var body: some View {
        if case .navigation(let link) = item.destination {
            NavigationDirectoryRow(store: store, catalog: catalog, link: link)
        } else {
            NavigationLink {
                destination
            } label: {
                DirectoryRow(title: item.title, subtitle: item.subtitle)
            }
        }
    }

    @ViewBuilder private var destination: some View {
        switch item.destination {
        case .guide(let guide):
            GuideReaderView(guide: guide)
        case .record(let record):
            CurriculumDetailView(store: store, catalog: catalog, source: .record(record))
        case .collection(let collection):
            CurriculumDetailView(store: store, catalog: catalog, source: .collection(collection))
        case .contest(let listing):
            ContestDetailView(listing: listing)
        case .major(let college, let item):
            CollegeView(college: college, selected: item)
        case .place(let place):
            PlaceDetailView(place: place)
        case .lab(let lab):
            LabDetailView(lab: lab)
        case .blog(let blog):
            BlogDetailView(blog: blog)
        case .navigation:
            EmptyView()
        }
    }
}
