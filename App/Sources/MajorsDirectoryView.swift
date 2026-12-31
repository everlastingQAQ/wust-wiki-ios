import SwiftUI
import WikiContract
import WikiCore

struct MajorsDirectoryView: View {
    let catalog: CampusCatalog
    @State private var query = ""

    private struct Match: Identifiable {
        let college: MajorCollege
        let majors: [MajorItem]
        var id: String { college.id }
    }

    private var matches: [Match] {
        catalog.majors.colleges.compactMap { college in
            if CampusSearchEngine.matches(query, in: college.name, college.address, college.location,
                                          college.teachingBuilding ?? "") {
                return Match(college: college, majors: college.majors)
            }
            let items = college.majors.filter { CampusSearchEngine.matches(query, in: $0.name, $0.tags) }
            return items.isEmpty ? nil : Match(college: college, majors: items)
        }
    }

    var body: some View {
        let results = matches
        List {
            Section("\(results.count) 个学院 · \(results.flatMap(\.majors).count) 个专业") {
                ForEach(results) { result in
                    NavigationLink {
                        CollegeView(college: result.college,
                                    selected: result.majors.count == 1 ? result.majors.first : nil)
                    } label: {
                        DirectoryRow(title: result.college.name,
                                     subtitle: result.majors.map(\.name).joined(separator: "、"))
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .browsingText()
        .overlay { if results.isEmpty { ContentUnavailableView.search(text: query) } }
        .navigationTitle("本科专业")
        .directorySearch($query, prompt: "搜索学院、专业或简称")
    }
}

struct CollegeView: View {
    let college: MajorCollege
    let selected: MajorItem?

    var body: some View {
        List {
            if let selected {
                Section("所选专业") { majorRow(selected) }
            }
            Section {
                Text(college.name).font(.headline)
                DirectoryField(label: "学院地址", text: college.address)
                DirectoryField(label: college.locationLabel ?? "办公地点", text: college.location)
                if let building = college.teachingBuilding {
                    DirectoryField(label: college.teachingBuildingLabel ?? "教学楼", text: building)
                }
                WebsiteLink(title: "学院官网", address: college.website)
                WebsiteLink(title: "办公地点来源", address: college.locationSource)
            } footer: {
                Text("办公地点和教学楼用途不同。上课地点请以当学期课表为准。")
            }
            let majors = college.majors.filter { $0.name != selected?.name }
            if !majors.isEmpty {
                Section(selected == nil ? "本科专业" : "其他本科专业") {
                    ForEach(majors, id: \.name) { major in majorRow(major) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("学院与专业")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func majorRow(_ major: MajorItem) -> some View {
        if major.url == college.website {
            DirectoryRow(title: major.name, subtitle: major.tags.replacingOccurrences(of: ",", with: " · "))
        } else {
            WebsiteLink(title: major.name, address: major.url,
                        detail: [major.tags, major.label].filter { !$0.isEmpty }.joined(separator: " · "))
        }
    }
}
