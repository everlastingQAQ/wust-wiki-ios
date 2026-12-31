import SwiftUI
import WikiContract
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
        store = AppStore(now: date ?? Date(), isUITest: date != nil || args.contains("-uiTestSeedSchoolSync"))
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
                .task {
                    guard !store.localReady else { return }
                    await store.loadLocalData()
                    if !store.isUITest { await store.restoreSchool() }
                    #if DEBUG
                    let args = ProcessInfo.processInfo.arguments
                    store.seedUITestData(schedule: args.contains("-uiTestSeedSampleSchedule"),
                                         grades: args.contains("-uiTestSeedSampleGrades"))
                    if args.contains("-uiTestSeedSchoolSync") { store.seedSchoolSync() }
                    #endif
                    await store.logLaunch()
                }
        }
    }
}

private enum AppTab: Hashable { case home, schedule, campus, profile }

private struct RootView: View {
    let store: AppStore
    @AppStorage("campus") private var savedCampus = Campus.huangjiahu.rawValue
    @State private var testCampus = Campus.huangjiahu
    @State private var tab = AppTab.home
    @State private var previewWeek: Int?
    @State private var width: CGFloat = 0
    @Environment(\.scenePhase) private var scenePhase

    private var campus: Binding<Campus> {
        if store.isUITest { return $testCampus }
        return Binding(get: { Campus(rawValue: savedCampus) ?? .huangjiahu },
                       set: { savedCampus = $0.rawValue })
    }

    var body: some View {
        Group {
            if store.localReady {
                // The Android app's order. Its 钱包 tab has no iOS module yet, so it is left out.
                TabView(selection: $tab) {
                    HomeView(store: store, campus: campus.wrappedValue) {
                        previewWeek = nil
                        tab = .schedule
                    }
                    .tabItem { Label("首页", systemImage: "house") }
                    .tag(AppTab.home)
                    NavigationStack { ScheduleView(store: store, campus: campus, previewWeek: $previewWeek) }
                        .tabItem { Label("课表", systemImage: "calendar") }
                        .tag(AppTab.schedule)
                    NavigationStack { CampusView(store: store) }
                        .tabItem { Label("校园", systemImage: "building.columns") }
                        .tag(AppTab.campus)
                    NavigationStack { ProfileView(store: store, campus: campus) }
                        .tabItem { Label("个人", systemImage: "person.crop.circle") }
                        .tag(AppTab.profile)
                }
            } else {
                // Fill the screen, so its width is known before the first tab appears.
                ProgressView("正在读取本机数据").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .environment(\.pageMargin, Metrics.margin(for: width))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .schoolPrivacyShield()
        .task(id: scenePhase) {
            guard scenePhase == .active, !store.isUITest else { return }
            while !Task.isCancelled {
                store.updateClock()
                let seconds = 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            }
        }
    }
}
