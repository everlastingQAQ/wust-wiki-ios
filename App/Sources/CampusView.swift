import SwiftUI
import WikiContract
import WikiCore

/// 校园: six topics, then the pages of the chosen one. Search opens from the toolbar.
struct CampusView: View {
    let store: AppStore
    @State private var topic = CampusTopic.overview
    @State private var searching = false
    @Environment(\.pageMargin) private var margin

    var body: some View {
        Group {
            if let catalog = store.catalog {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        TopicPicker(topic: $topic)
                        ForEach(topic.groups) { CampusGroupCard(group: $0, store: store, catalog: catalog) }
                    }
                    .padding(.horizontal, margin)
                    .padding(.top, 12)
                    .padding(.bottom, 20)
                }
                .browsingText()
                .modifier(CampusToolbar(store: store, catalog: catalog) { searching = true })
                .sheet(isPresented: $searching) { CampusSearchSheet(store: store, catalog: catalog) }
            } else {
                CatalogUnavailableView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Palette.canvas)
        .navigationTitle("校园")
        .toolbarTitleDisplayMode(.inlineLarge)
    }
}

/// The search button and 武科大导航 stand apart, as two separate pieces of glass.
private struct CampusToolbar: ViewModifier {
    let store: AppStore
    let catalog: CampusCatalog
    let search: @MainActor () -> Void

    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            content.toolbar {
                ToolbarItem(placement: .topBarTrailing) { searchButton }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) { navigation }
            }
        } else {
            plain(content)
        }
        #else
        plain(content)
        #endif
    }

    private func plain(_ content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .topBarTrailing) { searchButton }
            ToolbarItem(placement: .topBarTrailing) { navigation }
        }
    }

    private var searchButton: some View {
        Button(action: search) { Label("搜索校园", systemImage: "magnifyingglass") }
            .tint(Palette.ink)
            .accessibilityIdentifier("campus.searchButton")
    }

    private var navigation: some View {
        NavigationLink {
            NavigationDirectoryView(store: store, catalog: catalog)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "globe").foregroundStyle(Palette.tint).accessibilityHidden(true)
                Text("武科大导航").fontWeight(.medium).foregroundStyle(Palette.ink)
            }
            .padding(.horizontal, 4)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .accessibilityIdentifier("campus.navigation")
    }
}

// MARK: - Topics

/// Android's six topics, in its order.
enum CampusTopic: String, CaseIterable, Identifiable {
    case overview, campus, study, life, coder, about

    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: "概览"
        case .campus: "校园"
        case .study: "学习"
        case .life: "生活"
        case .coder: "Coder"
        case .about: "关于"
        }
    }

    /// 概览 joins three main groups. Every other topic shows its own, then 更多文章.
    var groups: [CampusGroup] {
        switch self {
        case .overview: [.guides, .living, .tech]
        case .campus: [.guides, .moreCampus]
        case .study: [.study, .moreStudy]
        case .life: [.living]
        case .coder: [.tech]
        case .about: [.site]
        }
    }
}

/// A capsule track with one raised capsule, 42 points tall. A system segmented control stops at 32.
/// Six segments cannot grow with accessibility text, so those sizes choose from a menu.
private struct TopicPicker: View {
    @Binding var topic: CampusTopic
    @Namespace private var space
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let inset: CGFloat = 3
    private static let height: CGFloat = 42

    var body: some View {
        if size.isAccessibilitySize { menu } else { segments }
    }

    private var segments: some View {
        HStack(spacing: 0) {
            ForEach(CampusTopic.allCases) { segment($0) }
        }
        .padding(Self.inset)
        .frame(height: Self.height)
        .background(Palette.segment, in: Capsule())
        .overlay {
            if contrast == .increased { Capsule().strokeBorder(Palette.hair, lineWidth: 1) }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .sensoryFeedback(.selection, trigger: topic)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("分类")
        .accessibilityIdentifier("campus.category")
    }

    private func segment(_ item: CampusTopic) -> some View {
        let selected = item == topic
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.28)) { topic = item }
        } label: {
            Text(item.title)
                .font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if selected { thumb.matchedGeometryEffect(id: "thumb", in: space) }
                }
                // The touch area covers the full height of the track.
                .contentShape(Rectangle().inset(by: -Self.inset))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("campus.topic.\(item.rawValue)")
    }

    /// The only raised part of the page, as on a system segmented control.
    private var thumb: some View {
        Capsule()
            .fill(Palette.thumb)
            .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            .overlay {
                if contrast == .increased { Capsule().strokeBorder(Palette.ink2, lineWidth: 1) }
            }
    }

    private var menu: some View {
        Menu {
            Picker("分类", selection: $topic) {
                ForEach(CampusTopic.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: Metrics.badgeGap) {
                Text(topic.title).font(.headline).foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                RowArrow(kind: .menu)
            }
            .cardRow(minHeight: Metrics.target)
            .background(Palette.segment, in: Capsule())
        }
        .accessibilityLabel("分类")
        .accessibilityValue(Text(topic.title))
        .accessibilityIdentifier("campus.category")
    }
}

// MARK: - Pages of a topic

/// One card of 校园. Rows and order come from Android's directory.
struct CampusGroup: Identifiable {
    enum Page { case majors, curricula, contests, places, clubs, blogs }
    enum Target {
        /// A bundled guide.
        case guide
        case page(Page)
        case web
    }

    struct Entry: Identifiable {
        /// The Wiki route, which also finds the title and description in the catalogue.
        let path: String
        let icon: EntryIcon
        var target = Target.guide
        /// Existing identifiers of rows that open a directory.
        var identifier: String?
        var id: String { path }
    }

    let title: String
    let entries: [Entry]
    var size = BadgeSize.row
    var id: String { title }

    static let guides = CampusGroup(title: "校园指南", entries: [
        Entry(path: "/campus/accommodation", icon: .accommodation),
        Entry(path: "/campus/enrollment", icon: EntryIcon("list.clipboard.fill", .blue)),
        Entry(path: "/campus/anti-fraud", icon: EntryIcon("shield.fill", .apricot)),
        Entry(path: "/campus/apps", icon: EntryIcon("square.grid.2x2.fill", .violet), target: .web)
    ])
    static let moreCampus = CampusGroup(title: "更多文章", entries: [
        Entry(path: "/campus", icon: EntryIcon("building.columns.fill", .blue)),
        Entry(path: "/campus/major", icon: .curricula, target: .page(.majors), identifier: "campus.majors"),
        Entry(path: "/campus/map", icon: EntryIcon("mappin.and.ellipse", .apricot), target: .web)
    ], size: .article)
    static let study = CampusGroup(title: "学业服务", entries: [
        Entry(path: "/study/curriculum", icon: EntryIcon("calendar", .jade)),
        Entry(path: "/study/grades", icon: .grades, target: .web),
        Entry(path: "/study/contest", icon: .contests, target: .page(.contests), identifier: "campus.contests"),
        Entry(path: "/study/course-grade-stats", icon: .average, target: .web)
    ])
    static let moreStudy = CampusGroup(title: "更多文章", entries: [
        Entry(path: "/study/status", icon: .curricula, target: .page(.curricula), identifier: "campus.curricula")
    ], size: .article)
    static let living = CampusGroup(title: "校园生活", entries: [
        Entry(path: "/life/delivery", icon: .delivery),
        Entry(path: "/life/food", icon: .food, identifier: "campus.food"),
        Entry(path: "/life/groups", icon: EntryIcon("person.3.fill", .violet), target: .web),
        Entry(path: "/life/nearby", icon: EntryIcon("map.fill", .jade), target: .page(.places), identifier: "campus.places")
    ])
    static let tech = CampusGroup(title: "技术交流", entries: [
        Entry(path: "/coder", icon: EntryIcon("chevron.left.forwardslash.chevron.right", .blue),
              target: .page(.clubs), identifier: "campus.coder"),
        Entry(path: "/coder/blog", icon: EntryIcon("text.book.closed.fill", .violet),
              target: .page(.blogs), identifier: "campus.blogs")
    ])
    static let site = CampusGroup(title: "站点资料", entries: [
        Entry(path: "/about", icon: EntryIcon("info.circle.fill", .gray), target: .web),
        Entry(path: "/contributing", icon: EntryIcon("square.and.pencil", .blue), target: .web),
        Entry(path: "/changelog", icon: EntryIcon("clock.arrow.circlepath", .jade), target: .web),
        Entry(path: "/blog-components", icon: EntryIcon("doc.richtext.fill", .apricot), target: .web),
        Entry(path: "/components", icon: EntryIcon("square.stack.3d.up.fill", .violet), target: .web)
    ])
}

extension CampusCatalog {
    func guide(_ route: String) -> GuideDocument? { guides.guides.first { $0.route == route } }

    /// The published name of a Wiki route. Short menu names win over article titles.
    func entryTitle(_ path: String) -> String {
        native.homeEntries.first { $0.to == path }?.title
            ?? native.shortcuts.first { $0.url == path }?.title
            ?? native.articles[path]?.title ?? guide(path)?.title ?? path
    }

    /// Empty when nothing readable was published, such as a lone emoji.
    func entryDescription(_ path: String) -> String {
        let text = native.homeEntries.first { $0.to == path }?.description
            ?? native.shortcuts.first { $0.url == path }?.description ?? ""
        return text.contains { $0.isLetter } ? text : ""
    }
}

private struct CampusGroupCard: View {
    let group: CampusGroup
    let store: AppStore
    let catalog: CampusCatalog

    var body: some View {
        SectionTitle(group.title)
        CardRows(group.entries, separator: EntryRow.separator(group.size)) { row($0) }
            .card()
    }

    @ViewBuilder private func row(_ entry: CampusGroup.Entry) -> some View {
        switch entry.target {
        case .guide:
            if let guide = catalog.guide(entry.path) {
                NavigationLink { GuideReaderView(guide: guide) } label: { label(entry) }
                    .buttonStyle(RowButtonStyle())
                    .accessibilityIdentifier(entry.identifier ?? "guide.\(entry.path)")
            }
        case .page(let page):
            NavigationLink { destination(page) } label: { label(entry) }
                .buttonStyle(RowButtonStyle())
                .accessibilityIdentifier(entry.identifier ?? "campus.\(entry.path)")
        case .web:
            Link(destination: WebPage.wiki(entry.path)) { label(entry, accessory: .web) }
                .buttonStyle(RowButtonStyle())
                .accessibilityHint(WebPage.hint)
                .accessibilityIdentifier("campus.web.\(entry.path)")
        }
    }

    /// 更多文章 lists names only, as on Android.
    private func label(_ entry: CampusGroup.Entry, accessory: RowAccessory = .page) -> some View {
        EntryRow(icon: entry.icon, title: catalog.entryTitle(entry.path),
                 subtitle: group.size == .article ? "" : catalog.entryDescription(entry.path),
                 size: group.size, accessory: accessory)
    }

    @ViewBuilder private func destination(_ page: CampusGroup.Page) -> some View {
        switch page {
        case .majors: MajorsDirectoryView(catalog: catalog)
        case .curricula: CurriculaDirectoryView(store: store, catalog: catalog)
        case .contests: ContestsDirectoryView(catalog: catalog)
        case .places: PlacesView(catalog: catalog)
        case .clubs: CoderDirectoryView(catalog: catalog)
        case .blogs: CoderDirectoryView(catalog: catalog, showBlogs: true)
        }
    }
}

// MARK: - Search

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

/// Full-text search over everything bundled with the app.
private struct CampusSearchSheet: View {
    let store: AppStore
    let catalog: CampusCatalog
    @State private var query = ""
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pageMargin) private var margin

    var body: some View {
        let empty = CampusSearchEngine.normalize(query).isEmpty
        let groups = empty ? [] : catalog.search.search(query)
        NavigationStack {
            List {
                ForEach(groups) { group in
                    Section("\(group.id.title) · \(group.results.count)") {
                        ForEach(group.results) { item in
                            CampusResultRow(store: store, catalog: catalog, item: item)
                                .accessibilityIdentifier("campus.result.\(item.id)")
                        }
                    }
                }
            }
            .wikiListCanvas()
            .scrollDismissesKeyboard(.immediately)
            .overlay {
                if empty {
                    ContentUnavailableView("搜索校园", systemImage: "magnifyingglass",
                                           description: Text("可搜索手册、专业、竞赛与地点。"))
                } else if groups.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { field }
            .browsingText()
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.accessibilityIdentifier("campus.searchCancel")
                }
            }
        }
        .tint(Palette.tint)
        .onAppear { focused = true }
        .onChange(of: query) { old, new in
            // One entry for each search, not for each letter.
            if old.isEmpty, !new.isEmpty { Task { await store.log(.search) } }
        }
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.ink2).accessibilityHidden(true)
            TextField("搜索手册、专业、竞赛与地点", text: $query)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("campus.search")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Palette.ink2)
                        .frame(width: Metrics.target, height: Metrics.target)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除")
            }
        }
        .padding(.leading, 14)
        .frame(minHeight: Metrics.target)
        .background(Palette.segment, in: Capsule())
        .padding(.horizontal, margin)
        .padding(.vertical, 8)
        .background(Palette.canvas)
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
