import SwiftUI
import WikiContract
import WikiCore

struct CoderDirectoryView: View {
    let catalog: CampusCatalog
    @State private var showBlogs: Bool
    @State private var query = ""

    init(catalog: CampusCatalog, showBlogs: Bool = false) {
        self.catalog = catalog
        _showBlogs = State(initialValue: showBlogs)
    }

    private var entries: [CampusSearchResult] {
        catalog.search.results(in: .coder, query: query).filter { item in
            if case .blog = item.destination { return showBlogs }
            return !showBlogs
        }
    }

    var body: some View {
        let matches = entries
        List {
            Section {
                Picker("类型", selection: $showBlogs) {
                    Text("俱乐部").tag(false)
                    Text("校友博客").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("coder.type")
            }
            Section {
                if matches.isEmpty { ContentUnavailableView.search(text: query) }
                ForEach(matches) { item in
                    switch item.destination {
                    case .lab(let lab):
                        NavigationLink {
                            LabDetailView(lab: lab)
                        } label: {
                            DirectoryRow(title: lab.name, subtitle: labSummary(lab))
                        }
                    case .blog(let blog):
                        NavigationLink {
                            BlogDetailView(blog: blog)
                        } label: {
                            DirectoryRow(title: blog.title, subtitle: blog.desc)
                        }
                    default:
                        EmptyView()
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .browsingText()
        .navigationTitle("俱乐部与校友博客")
        .directorySearch($query, prompt: "搜索名称、作者或标签")
    }

    private func labSummary(_ lab: LabEntry) -> String {
        [lab.belong, lab.tags.replacingOccurrences(of: ",", with: " · ")]
            .filter { !$0.isEmpty && $0 != lab.name }
            .joined(separator: " · ")
    }
}

struct LabDetailView: View {
    let lab: LabEntry

    var body: some View {
        List {
            Section {
                Text(lab.name).font(.headline)
                DirectoryField(label: "所属单位", text: lab.belong)
                DirectoryField(label: "关键词", text: lab.tags.replacingOccurrences(of: ",", with: " · "))
                DirectoryField(label: "活动地点", text: lab.addr)
                DirectoryField(label: "公开 QQ 群", text: lab.qq).textSelection(.enabled)
                DirectoryField(label: "加入方式", text: lab.join)
                DirectoryField(label: "活动计划", text: lab.plan)
                DirectoryField(label: "说明", text: lab.note)
            }
            Section {
                WebsiteLink(title: "俱乐部网站", address: lab.website)
                if !lab.github.isEmpty {
                    WebsiteLink(title: "GitHub", address: "https://github.com/" + lab.github)
                }
                WebsiteLink(title: "查看俱乐部目录", address: "https://wiki.wustacm.com/coder")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("俱乐部")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct BlogDetailView: View {
    let blog: BlogEntry

    var body: some View {
        List {
            Section {
                DirectoryRow(title: blog.title, subtitle: blog.desc)
                DirectoryField(label: "作者", text: blog.author)
                DirectoryField(label: "技术栈", text: blog.archs.joined(separator: " · "))
                DirectoryField(label: "介绍", text: blog.comment)
                DirectoryField(label: "关键词", text: blog.tags)
                DirectoryField(label: "所属单位", text: blog.belong)
            }
            Section {
                WebsiteLink(title: "阅读博客", address: blog.link)
                WebsiteLink(title: "订阅源", address: blog.feed)
                if !blog.github.isEmpty {
                    WebsiteLink(title: "GitHub", address: "https://github.com/" + blog.github)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("校友博客")
        .navigationBarTitleDisplayMode(.inline)
    }
}
