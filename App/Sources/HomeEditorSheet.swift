import SwiftUI

/// 编辑首页: the order of the sections, which of them show, and the clock.
struct HomeEditorSheet: View {
    @Binding var layout: HomeLayout
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(layout.editable) { section in
                        Toggle(section.title, isOn: shows(section))
                            .accessibilityIdentifier("home.editor.section.\(section.rawValue)")
                    }
                    .onMove { layout.move(from: $0, to: $1) }
                } header: {
                    Text("板块")
                } footer: {
                    Text("拖动右侧把手调整顺序。设置只保存在本机。")
                }
                Section("今日课表") {
                    Toggle("隐藏时钟", isOn: Binding(get: { !layout.showsClock }, set: { layout.showsClock = !$0 }))
                        .accessibilityIdentifier("home.editor.clock")
                }
                Section {
                    Button("恢复默认") { withAnimation { layout = HomeLayout() } }
                        .disabled(layout == HomeLayout())
                        .accessibilityIdentifier("home.editor.reset")
                }
            }
            .environment(\.editMode, .constant(.active))
            .tint(Palette.tintFill)
            .accessibilityIdentifier("home.editor")
            .navigationTitle("编辑首页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("home.editor.done")
                }
            }
        }
        .tint(Palette.tint)
        .presentationDetents([.medium, .large])
    }

    private func shows(_ section: HomeSection) -> Binding<Bool> {
        Binding(get: { !layout.hidden.contains(section) }, set: { shown in
            if shown { layout.hidden.remove(section) } else { layout.hidden.insert(section) }
        })
    }
}
