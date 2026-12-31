import SwiftUI
import SchoolSession
import WikiContract
import WikiCore

struct TermSettingsSheet: View {
    let store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var term: String
    @State private var monday: Date
    @State private var custom: Bool
    @State private var action = LocalAction()

    init(store: AppStore) {
        self.store = store
        let term = store.termId
        let saved = store.local.terms.override(for: term)
        _term = State(initialValue: term)
        _monday = State(initialValue: Self.suggestedMonday(store, term: term))
        _custom = State(initialValue: saved != nil)
    }

    private static func suggestedMonday(_ store: AppStore, term: String) -> Date {
        let saved = store.local.terms.override(for: term)?.week1Monday
        let school = store.school.terms.first { $0.id == term }?.week1Monday
        let bundled = store.terms?.terms.first { $0.id == term }?.week1Monday
        return CampusCalendar.monday(containing: CampusCalendar.date(saved ?? school ?? bundled) ?? store.now)
    }

    private var preview: TeachingWeek {
        let override = UserTermOverride(termId: term, week1Monday: CampusCalendar.dayString(monday),
                                        updatedAtISO8601: ISO8601DateFormatter().string(from: store.now))
        var overrides = store.local.terms.overrides.filter { $0.termId != term }
        if custom { overrides.append(override) }
        return TeachingWeekCalculator.calculate(now: store.now, document: store.terms, termId: term,
                                                overrides: overrides, syncedTerms: store.school.terms.map(\.definition))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("当前学期", selection: $term) {
                        ForEach(Set(store.termIDs + [term]).sorted(), id: \.self) { id in Text(termTitle(id)).tag(id) }
                    }
                    .accessibilityIdentifier("term.picker")
                    .onChange(of: term) { _, id in
                        custom = store.local.terms.override(for: id) != nil
                        monday = Self.suggestedMonday(store, term: id)
                    }
                } footer: {
                    Text("切换学期会保留其他学期的课程和第一周设置。")
                }
                Section {
                    Toggle("自定义第 1 周", isOn: $custom)
                        .accessibilityIdentifier("term.override")
                    if custom {
                        DatePicker("第 1 周周一", selection: Binding(
                            get: { monday },
                            set: { monday = CampusCalendar.monday(containing: $0) }
                        ), displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .accessibilityIdentifier("term.monday")
                        Text("第 1 周从 \(CampusCalendar.dayString(monday)) 周一开始")
                            .font(.subheadline)
                            .foregroundStyle(Palette.ink2)
                    } else if let date = store.school.terms.first(where: { $0.id == term })?.week1Monday {
                        Text("教务同步的第 1 周周一为 \(date)").font(.subheadline)
                        if store.school.calendarOutdated {
                            Notice("最近一次同步未能更新校历，仍使用之前确认的日期。", font: .footnote)
                        }
                    } else if let baseline = store.terms?.terms.first(where: { $0.id == term }),
                              baseline.confirmed, let date = baseline.week1Monday {
                        Text("校历第 1 周周一为 \(date)").font(.subheadline)
                    } else {
                        Text("校历尚未确认。请核对学校通知，再开启自定义设置。")
                            .font(.subheadline)
                            .foregroundStyle(Palette.ink2)
                    }
                    if custom {
                        Button("恢复默认校历") { custom = false }
                            .accessibilityIdentifier("term.reset")
                    }
                } footer: {
                    Text("按北京时间计算。选择任意日期会自动对齐到当周周一。")
                }
                Section("保存后") {
                    Text("今天 · \(preview.title)")
                        .font(.body.weight(.medium))
                        .accessibilityIdentifier("term.preview")
                    if preview == .outOfRange { Notice("日期超出本学期范围，请核对学期和第 1 周日期。") }
                }
            }
            .navigationTitle("学期与教学周")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        action.perform {
                            try await store.selectTerm(term, week1: custom ? monday : nil)
                            dismiss()
                        }
                    }
                    .accessibilityIdentifier("term.save")
                }
            }
            .environment(\.calendar, CampusCalendar.calendar)
            .environment(\.timeZone, CampusCalendar.calendar.timeZone)
            .environment(\.locale, Locale(identifier: "zh_CN"))
            .interactiveDismissDisabled(action.running)
            .localAction(action)
        }
    }
}
