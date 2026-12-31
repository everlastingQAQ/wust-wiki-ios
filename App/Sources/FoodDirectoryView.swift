import SwiftUI
import UIKit
import WikiContract
import WikiCore

struct FoodDirectoryView: View {
    enum Page {
        case canteens
        case stalls(FoodCanteen)
        case dishes(FoodStall)
        case detail(FoodDish)

        var title: String {
            switch self {
            case .canteens: "食堂美食"
            case .stalls(let canteen): canteen.name
            case .dishes(let stall): stall.name
            case .detail: "菜品详情"
            }
        }
    }

    private enum Response {
        case loading, unavailable
        case canteens([FoodCanteen])
        case stalls([FoodStall])
        case dishes([FoodDish])
        case detail(FoodDish)
    }

    let store: AppStore
    let catalog: CampusCatalog
    var page: Page = .canteens
    @State private var response: Response = .loading
    @State private var retry = 0

    var body: some View {
        List {
            switch response {
            case .loading:
                ProgressView("正在读取菜单…")
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            case .unavailable:
                fallback
            case .canteens(let items):
                Section {
                    ForEach(items) { canteen in
                        NavigationLink {
                            FoodDirectoryView(store: store, catalog: catalog, page: .stalls(canteen))
                        } label: {
                            DirectoryRow(title: canteen.name, subtitle: canteen.location ?? canteen.description ?? "",
                                         symbol: "fork.knife", tint: CampusCategory.life.tint)
                        }
                    }
                } header: {
                    Text("选择食堂")
                } footer: {
                    Text("匿名在线浏览，不保存浏览记录。档口、供应和价格以现场为准。")
                }
            case .stalls(let items):
                let floors = Dictionary(grouping: items) { $0.floorName ?? "档口" }
                ForEach(floors.keys.sorted(), id: \.self) { floor in
                    Section(floor) {
                        ForEach(floors[floor] ?? []) { stall in
                            NavigationLink {
                                FoodDirectoryView(store: store, catalog: catalog, page: .dishes(stall))
                            } label: {
                                DirectoryRow(title: stall.name, subtitle: [stall.category, stall.address, stall.openTime]
                                    .compactMap { $0 }.joined(separator: " · "))
                            }
                        }
                    }
                }
            case .dishes(let items):
                if case .dishes(let stall) = page {
                    Section {
                        DirectoryRow(title: stall.name, subtitle: stall.description ?? "")
                        if let address = stall.address { DirectoryField(label: "位置", text: address) }
                        if let time = stall.openTime { DirectoryField(label: "营业时间", text: time) }
                    }
                }
                Section("菜品 · \(items.count) 款") {
                    ForEach(items) { dish in
                        NavigationLink {
                            FoodDirectoryView(store: store, catalog: catalog, page: .detail(dish))
                        } label: {
                            DirectoryRow(title: dish.name, subtitle: [dish.priceLabel, dish.category]
                                .compactMap { $0 }.joined(separator: " · "))
                        }
                    }
                }
            case .detail(let dish):
                DishDetails(store: store, dish: dish)
            }
        }
        .listStyle(.insetGrouped)
        .browsingText()
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: retry) { await load() }
    }

    @ViewBuilder private var fallback: some View {
        Section {
            ContentUnavailableView("菜单暂不可用", systemImage: "wifi.slash",
                                   description: Text("请检查网络或稍后再试。仍可离线阅读校园手册。"))
                .accessibilityIdentifier("food.unavailable")
            Button("重新加载") {
                response = .loading
                retry += 1
            }
        }
        Section("其他方式") {
            if let guide = catalog.guide("/life/delivery") {
                NavigationLink {
                    GuideReaderView(guide: guide)
                } label: {
                    DirectoryRow(title: guide.title, subtitle: "可离线")
                }
                .accessibilityIdentifier("food.offlineGuide")
            }
            WebsiteLink(title: "网页版美食推荐", address: "https://wiki.wustacm.com/life/food")
        }
    }

    private func load() async {
        guard case .loading = response else { return }
        let start = Date()
        do {
            let next: Response
            switch page {
            case .canteens:
                let items = try await store.food.fetchCanteens()
                next = items.isEmpty ? .unavailable : .canteens(items)
            case .stalls(let canteen):
                let items = try await store.food.fetchStalls(canteenId: canteen.id)
                next = items.isEmpty ? .unavailable : .stalls(items)
            case .dishes(let stall):
                let items = try await store.food.fetchDishes(stallId: stall.id)
                next = items.isEmpty ? .unavailable : .dishes(items)
            case .detail(let dish):
                next = .detail(try await store.food.fetchDish(id: dish.id))
            }
            guard !Task.isCancelled else { return }
            response = next
            await store.log(.fetchFood, since: start)
        } catch {
            guard !Task.isCancelled else { return }
            response = .unavailable
            await store.log(.fetchFood, .failure, since: start)
        }
    }
}

private extension FoodDish {
    var priceLabel: String? {
        guard let price, price >= 0 else { return nil }
        let suffix = unit.map { " / \($0)" } ?? ""
        return "¥\(price.formatted(.number.precision(.fractionLength(0...2))))" + suffix
    }
}

private struct DishDetails: View {
    let store: AppStore
    let dish: FoodDish
    @State private var image: UIImage?

    var body: some View {
        Section {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel(Text(dish.name))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(dish.name).font(.title3.bold())
                if let price = dish.priceLabel {
                    Text(price).font(.headline.monospacedDigit()).foregroundStyle(Color.accentColor)
                }
            }
            if let text = dish.description { Text(text) }
            if let tags = dish.tags, !tags.isEmpty {
                Text(tags.joined(separator: " · ")).font(.footnote).foregroundStyle(Color.secondary)
            }
            if let stall = dish.stallName { DirectoryField(label: "档口", text: stall) }
            if let location = dish.locationText { DirectoryField(label: "位置", text: location) }
        } footer: {
            Text("价格与供应情况以档口现场为准。")
        }
        .task(id: dish.cover?.mediaId) {
            guard let id = dish.cover?.mediaId, image == nil else { return }
            let start = Date()
            do {
                let data = try await store.food.fetchMedia(id: id, size: .medium)
                guard !Task.isCancelled else { return }
                image = UIImage(data: data)
                await store.log(.fetchFood, image == nil ? .failure : .success, since: start)
            } catch {
                if !Task.isCancelled { await store.log(.fetchFood, .failure, since: start) }
            }
        }
    }
}
