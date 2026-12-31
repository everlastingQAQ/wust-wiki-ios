import SwiftUI
import WikiContract
import WikiCore

struct NavigationDirectoryView: View {
    let store: AppStore
    let catalog: CampusCatalog
    @State private var query = ""

    private var matches: Set<String> {
        let items = catalog.search.results(in: .navigation, query: query)
        return Set(items.compactMap { item -> String? in
            guard case .navigation(let link) = item.destination else { return nil }
            return link.url
        })
    }

    var body: some View {
        let urls = matches
        List {
            ForEach(catalog.native.navigation) { group in
                let links = group.links.filter { urls.contains($0.url) }
                if !links.isEmpty {
                    Section(group.title) {
                        ForEach(links, id: \.url) { link in
                            NavigationDirectoryRow(store: store, catalog: catalog, link: link)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .browsingText()
        .overlay { if urls.isEmpty { ContentUnavailableView.search(text: query) } }
        .navigationTitle("武科大导航")
        .directorySearch($query, prompt: "搜索网站、服务与关键词")
    }
}

struct NavigationDirectoryRow: View {
    let store: AppStore
    let catalog: CampusCatalog
    let link: NavLink

    private var row: some View {
        DirectoryRow(title: link.title, subtitle: link.description)
    }

    var body: some View {
        switch link.url {
        case "/study/status":
            NavigationLink { CurriculaDirectoryView(store: store, catalog: catalog) } label: { row }
        case "/study/contest":
            NavigationLink { ContestsDirectoryView(catalog: catalog) } label: { row }
        case "/campus/major":
            NavigationLink { MajorsDirectoryView(catalog: catalog) } label: { row }
        case "/coder", "/coder/blog":
            NavigationLink {
                CoderDirectoryView(catalog: catalog, showBlogs: link.url == "/coder/blog")
            } label: { row }
        case "/life/food":
            NavigationLink { FoodDirectoryView(store: store, catalog: catalog) } label: { row }
        default:
            if let guide = catalog.guides.guides.first(where: { $0.route == link.url }) {
                NavigationLink { GuideReaderView(guide: guide) } label: { row }
            } else if let url = CampusSearchEngine.navigationURL(link.url) {
                WebsiteLink(title: link.title, address: url.absoluteString, detail: link.description)
                    .accessibilityHint(Text(link.note ?? "在浏览器打开"))
            }
        }
    }
}
