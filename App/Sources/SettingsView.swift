import SwiftUI
import WikiContract

struct SettingsView: View {
    let store: AppStore
    @Binding var campus: Campus
    @State private var showingDiagnostics = false
    @State private var taps = 0

    var body: some View {
        List {
            Section("校园") {
                Picker("校区", selection: $campus) {
                    ForEach(Campus.allCases, id: \.self) { value in Text(value.title).tag(value) }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("settings.campus")
                Label(store.terms == nil ? "校历加载失败" : "离线可用", systemImage: "internaldrive")
                    .accessibilityIdentifier("settings.offline")
            }
            Section("应用信息") {
                #if PREVIEW_DIAGNOSTICS
                Button {
                    taps += 1
                    if taps == 5 {
                        taps = 0
                        showingDiagnostics = true
                    }
                } label: { version }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("settings.version")
                .accessibilityHint("连续轻点五次打开诊断")
                #if DEBUG
                if store.isUITest {
                    diagnosticsButton
                }
                #endif
                #else
                version.accessibilityIdentifier("settings.version")
                diagnosticsButton
                #endif
                NavigationLink("关于") {
                    List {
                        Text("武科大 Wiki").font(.title2.bold())
                        Text("学生维护 · 非学校官方应用")
                        Text("校园生活指南 · M0 离线体验版。课程和绩点仅供演示。")
                    }.navigationTitle("关于")
                }
                .accessibilityIdentifier("settings.about")
            }
            Section("隐私") {
                Text("仅在本机保存校区偏好。诊断保存在内存中，由你主动复制或分享。")
                    .accessibilityIdentifier("settings.privacy")
            }
        }
        .navigationTitle("设置")
        .sheet(isPresented: $showingDiagnostics) { DiagnosticsSheet(store: store) }
    }

    private var version: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("版本 \(store.version) (\(store.build))")
            Text(store.channel.rawValue).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var diagnosticsButton: some View {
        Button("帮助与诊断") { showingDiagnostics = true }
            .accessibilityIdentifier("settings.diagnosticsButton")
    }
}
