import SwiftUI
import UIKit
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
                tabs
            } else {
                // Fill the screen, so its width is known before the first tab appears.
                ProgressView("正在读取本机数据")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.canvas)
            }
        }
        .tint(Palette.tint)
        .environment(\.pageMargin, Metrics.margin(for: width))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .schoolPrivacyShield()
        .onReceive(Self.unlocked) { _ in
            Task { await store.retryLockedStorage() }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active, !store.isUITest else { return }
            await store.retryLockedStorage()
            while !Task.isCancelled {
                store.updateClock()
                let seconds = 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            }
        }
    }

    /// Files and the school session are locked with the device. Read them as soon as it opens.
    private static let unlocked = NotificationCenter.default
        .publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)

    /// The Android app's order. Its 钱包 tab has no iOS module yet, so it is left out.
    @ViewBuilder private var tabs: some View {
        if #available(iOS 18, *) {
            TabView(selection: $tab) {
                Tab("首页", systemImage: "house.fill", value: AppTab.home) { home }
                Tab("课表", systemImage: "calendar", value: AppTab.schedule) { schedule }
                Tab("校园", systemImage: "building.columns.fill", value: AppTab.campus) { directory }
                Tab("个人", systemImage: "person.crop.circle.fill", value: AppTab.profile) { profile }
            }
        } else {
            TabView(selection: $tab) {
                home.tabItem { Label("首页", systemImage: "house.fill") }.tag(AppTab.home)
                schedule.tabItem { Label("课表", systemImage: "calendar") }.tag(AppTab.schedule)
                directory.tabItem { Label("校园", systemImage: "building.columns.fill") }.tag(AppTab.campus)
                profile.tabItem { Label("个人", systemImage: "person.crop.circle.fill") }.tag(AppTab.profile)
            }
        }
    }

    private var home: some View {
        HomeView(store: store, campus: campus.wrappedValue) {
            previewWeek = nil
            tab = .schedule
        }
    }

    private var schedule: some View {
        NavigationStack { ScheduleView(store: store, campus: campus, previewWeek: $previewWeek) }
    }

    private var directory: some View {
        NavigationStack { CampusView(store: store) }
    }

    private var profile: some View {
        NavigationStack { ProfileView(store: store, campus: campus) }
    }
}
