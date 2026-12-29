import MapKit
import SwiftUI
import WikiContract
import WikiCore

struct PlacesView: View {
    let catalog: CampusCatalog
    @State private var query = ""

    var body: some View {
        let results = catalog.search.results(in: .places, query: query)
        List {
            Section {
                ForEach(results) { item in
                    if case .place(let place) = item.destination {
                        NavigationLink {
                            PlaceDetailView(place: place)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                DirectoryBadge(title: place.area, tint: .teal)
                                DirectoryRow(title: place.name, subtitle: place.category)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            } footer: {
                Text("坐标来源为 © OpenStreetMap 贡献者及 Wikidata。打开苹果地图时会传递所选地点的名称和坐标。")
            }
        }
        .listStyle(.insetGrouped)
        .overlay { if results.isEmpty { ContentUnavailableView.search(text: query) } }
        .navigationTitle("校区与地点")
        .directorySearch($query, prompt: "搜索校区、交通或周边去处")
    }
}

struct PlaceDetailView: View {
    let place: Place
    @State private var failed = false

    private var coordinate: CLLocationCoordinate2D? {
        guard place.coordinates.count == 2 else { return nil }
        let value = CLLocationCoordinate2D(latitude: place.coordinates[1], longitude: place.coordinates[0])
        return CLLocationCoordinate2DIsValid(value) ? value : nil
    }

    var body: some View {
        List {
            Section {
                DirectoryBadge(title: place.area, tint: .teal)
                DirectoryRow(title: place.name, subtitle: place.category)
                if let coordinate {
                    DirectoryField(label: "纬度", text: String(coordinate.latitude)).textSelection(.enabled)
                    DirectoryField(label: "经度", text: String(coordinate.longitude)).textSelection(.enabled)
                    Button {
                        let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
                        item.name = place.name
                        failed = !item.openInMaps()
                    } label: {
                        Label("在苹果地图中打开", systemImage: "map")
                    }
                    if failed { Text("无法打开地图，请稍后重试。").foregroundStyle(.secondary) }
                }
            }
            Section("坐标来源") {
                if place.source.contains("openstreetmap.org") {
                    WebsiteLink(title: "© OpenStreetMap 贡献者", address: place.source)
                    WebsiteLink(title: "开放数据库许可协议（ODbL）", address: "https://www.openstreetmap.org/copyright")
                } else {
                    WebsiteLink(title: "Wikidata · CC0", address: place.source)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("地点详情")
        .navigationBarTitleDisplayMode(.inline)
    }
}
