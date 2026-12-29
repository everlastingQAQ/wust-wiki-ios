import SwiftUI
import WikiCore

@main
@MainActor
struct WUSTWikiApp: App {
    private let store: AppStore
    private let theme: ColorScheme?
    private let typeSize: DynamicTypeSize?

    init() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        func option(_ key: String) -> String? {
            guard let index = args.firstIndex(of: key), index + 1 < args.count else { return nil }
            return args[index + 1]
        }
        let date = option("-uiTestFixedDate").flatMap { ISO8601DateFormatter().date(from: $0) }
        store = AppStore(now: date ?? Date(), isUITest: date != nil)
        switch option("-uiTestTheme") {
        case "light": theme = .light
        case "dark": theme = .dark
        default: theme = nil
        }
        switch option("-uiTestDynamicType") {
        case "standard": typeSize = .large
        case "ax3": typeSize = .accessibility3
        default: typeSize = nil
        }
        #else
        store = AppStore(now: Date())
        theme = nil
        typeSize = nil
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView(store: store)
                .preferredColorScheme(theme)
                .transformEnvironment(\.dynamicTypeSize) { size in
                    if let typeSize { size = typeSize }
                }
                .task { await store.logLaunch() }
        }
    }
}

private struct RootView: View {
    let store: AppStore
    @AppStorage("campus") private var savedCampus = Campus.huangjiahu.rawValue
    @State private var testCampus = Campus.huangjiahu

    private var campus: Binding<Campus> {
        if store.isUITest { return $testCampus }
        return Binding(get: { Campus(rawValue: savedCampus) ?? .huangjiahu },
                       set: { savedCampus = $0.rawValue })
    }

    var body: some View {
        TabView {
            NavigationStack { TodayView(store: store, campus: campus.wrappedValue) }
                .tabItem { Label("今日", systemImage: "calendar") }
            NavigationStack { CampusView(store: store) }
                .tabItem { Label("校园", systemImage: "building.columns") }
            NavigationStack { SettingsView(store: store, campus: campus) }
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
    }
}
