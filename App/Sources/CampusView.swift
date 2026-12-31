import SwiftUI
import WikiContract
import WikiCore

struct CampusView: View {
    let store: AppStore
    @State private var query = ""
    @State private var category = CampusCategory.overview
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        Group {
            if let catalog = store.catalog {
                List {
                    if CampusSearchEngine.normalize(query).isEmpty {
                        categoryPicker
                        CampusHub(store: store, catalog: catalog, category: category)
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
                .browsingText()
                .directorySearch($query, prompt: "搜索手册、专业、竞赛与地点")
                .onChange(of: query) { _, value in
                    if !value.isEmpty { Task { await store.log(.search) } }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink {
                            NavigationDirectoryView(store: store, catalog: catalog)
                        } label: {
                            Text("武科大导航").dynamicTypeSize(...DynamicTypeSize.xLarge)
                        }
                        .accessibilityIdentifier("campus.navigation")
                    }
                }
            } else {
                CatalogUnavailableView()
            }
        }
        .navigationTitle("校园")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Segments cannot grow with accessibility text, so those sizes choose from a menu.
    @ViewBuilder private var categoryPicker: some View {
        let picker = Picker("分类", selection: $category) {
            ForEach(CampusCategory.allCases, id: \.self) { value in Text(value.title).tag(value) }
        }
        .accessibilityIdentifier("campus.category")
        if size.isAccessibilitySize {
            picker.pickerStyle(.menu)
        } else {
            Section {
                picker.pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        }
    }
}

/// The Android app's categories. 概览 lists every section, and the others narrow it down.
enum CampusCategory: CaseIterable {
    case overview, campus, study, life, coder

    var title: String {
        switch self {
        case .overview: "概览"
        case .campus: "校园"
        case .study: "学习"
        case .life: "生活"
        case .coder: "Coder"
        }
    }

    /// One colour per category, shared by every icon in it.
    var tint: Color {
        switch self {
        case .overview, .campus: .accentColor
        case .study: .indigo
        case .life: .teal
        case .coder: .purple
        }
    }
}

extension CampusCatalog {
    func guide(_ route: String) -> GuideDocument? { guides.guides.first { $0.route == route } }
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
    let category: CampusCategory

    private func shows(_ section: CampusCategory) -> Bool { category == .overview || category == section }

    var body: some View {
        if shows(.campus) { campusSections }
        if shows(.study) { studySection }
        if shows(.life) { lifeSection }
        if shows(.coder) { coderSection }
    }

    @ViewBuilder private var campusSections: some View {
        let tint = CampusCategory.campus.tint
        Section("校园指南") {
            guide("/campus/accommodation", symbol: "bed.double.fill", tint: tint)
            guide("/campus/enrollment", symbol: "list.clipboard.fill", tint: tint)
            guide("/campus/anti-fraud", symbol: "exclamationmark.shield.fill", tint: tint)
        }
        Section("更多文章") {
            guide("/campus", symbol: "building.columns.fill", tint: tint)
            NavigationLink {
                MajorsDirectoryView(catalog: catalog)
            } label: {
                DirectoryRow(title: "本科专业", subtitle: "学院、专业与教学楼", symbol: "graduationcap.fill", tint: tint)
            }
            .accessibilityIdentifier("campus.majors")
            NavigationLink {
                GuidesListView(catalog: catalog)
            } label: {
                DirectoryRow(title: "校园手册", subtitle: "全部 \(catalog.guides.guides.count) 篇，可离线阅读",
                             symbol: "book.closed.fill", tint: tint)
            }
            .accessibilityIdentifier("campus.guides")
        }
    }

    private var studySection: some View {
        let tint = CampusCategory.study.tint
        return Section("学业服务") {
            NavigationLink {
                CurriculaDirectoryView(store: store, catalog: catalog)
            } label: {
                DirectoryRow(title: "培养方案", subtitle: "按学院和专业查找", symbol: "doc.text.fill", tint: tint)
            }
            .accessibilityIdentifier("campus.curricula")
            NavigationLink {
                ContestsDirectoryView(catalog: catalog)
            } label: {
                DirectoryRow(title: "竞赛目录", subtitle: "2025 年与 2024 年认定赛事", symbol: "trophy.fill", tint: tint)
            }
            .accessibilityIdentifier("campus.contests")
            guide("/study/curriculum", symbol: "calendar", tint: tint)
        }
    }

    private var lifeSection: some View {
        let tint = CampusCategory.life.tint
        return Section("校园生活") {
            guide("/life/delivery", symbol: "shippingbox.fill", tint: tint)
            NavigationLink {
                FoodDirectoryView(store: store, catalog: catalog)
            } label: {
                DirectoryRow(title: "食堂美食", subtitle: "在线浏览档口与菜品", symbol: "fork.knife", tint: tint)
            }
            .accessibilityIdentifier("campus.food")
            NavigationLink {
                PlacesView(catalog: catalog)
            } label: {
                DirectoryRow(title: "校区与地点", subtitle: "校园、交通与周边去处", symbol: "map.fill", tint: tint)
            }
            .accessibilityIdentifier("campus.places")
        }
    }

    private var coderSection: some View {
        let tint = CampusCategory.coder.tint
        return Section("技术交流") {
            NavigationLink {
                CoderDirectoryView(catalog: catalog)
            } label: {
                DirectoryRow(title: "俱乐部", subtitle: "实验室与学生社团", symbol: "person.2.fill", tint: tint)
            }
            .accessibilityIdentifier("campus.coder")
            NavigationLink {
                CoderDirectoryView(catalog: catalog, showBlogs: true)
            } label: {
                DirectoryRow(title: "校友博客", subtitle: "同学与校友的个人站点", symbol: "text.book.closed.fill", tint: tint)
            }
            .accessibilityIdentifier("campus.blogs")
        }
    }

    @ViewBuilder private func guide(_ route: String, symbol: String, tint: Color) -> some View {
        if let guide = catalog.guide(route) {
            NavigationLink {
                GuideReaderView(guide: guide)
            } label: {
                DirectoryRow(title: guide.title, subtitle: guide.description, symbol: symbol, tint: tint)
            }
            .accessibilityIdentifier("guide.\(guide.route)")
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
