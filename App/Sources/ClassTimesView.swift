import SwiftUI
import WikiContract
import WikiCore

/// The bell times that the timetable and 首页 use, for both campuses.
struct ClassTimesView: View {
    let store: AppStore
    @State private var campus: Campus

    init(store: AppStore, campus: Campus) {
        self.store = store
        _campus = State(initialValue: campus)
    }

    private struct Period: Identifiable {
        let title: String
        let sections: [Int]
        var id: String { title }
    }

    /// Clock strings are zero-padded, so they compare in time order.
    private func periods(_ times: [[String]]) -> [Period] {
        func sections(from start: String, before end: String) -> [Int] {
            times.indices.filter { times[$0].count == 2 && times[$0][0] >= start && times[$0][0] < end }.map { $0 + 1 }
        }
        return [
            Period(title: "上午", sections: sections(from: "00:00", before: "12:00")),
            Period(title: "下午", sections: sections(from: "12:00", before: "18:00")),
            Period(title: "晚上", sections: sections(from: "18:00", before: "24:00"))
        ].filter { !$0.sections.isEmpty }
    }

    var body: some View {
        let times = store.times(campus)
        List {
            Section {
                Picker("校区", selection: $campus) {
                    ForEach(Campus.allCases, id: \.self) { value in Text("\(value.title)校区").tag(value) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("times.campus")
            } footer: {
                Text("这里只用于查看。课表使用的作息可在“课表”或“个人”中更改，请以学校最新通知为准。")
            }
            if times.isEmpty {
                Text("作息资料加载失败").foregroundStyle(Color.secondary)
            }
            ForEach(periods(times)) { period in
                Section(period.title) {
                    ForEach(period.sections, id: \.self) { section in
                        LabeledContent("第 \(section) 节") {
                            Text(times[section - 1].joined(separator: "–")).monospacedDigit()
                        }
                        .accessibilityIdentifier("times.section.\(section)")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .browsingText()
        .navigationTitle("上课时间")
        .navigationBarTitleDisplayMode(.inline)
    }
}
