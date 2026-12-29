import SwiftUI
import WikiCore

struct TodayView: View {
    let store: AppStore
    let campus: Campus
    @Environment(\.dynamicTypeSize) private var size

    private var flow: AnyLayout {
        size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
    }

    private var weekTitle: String {
        switch store.teachingWeek {
        case .unconfirmed: "教学周待确认"
        case .beforeTerm: "学期尚未开始"
        case .outOfRange: "暂无可用校历"
        case .week(let week): "第 \(week) 教学周"
        }
    }

    private var day: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter.string(from: store.now)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("学生维护 · 非学校官方应用")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("today.disclaimer")
                flow {
                    Text(day).font(.title2.bold()).accessibilityIdentifier("today.date")
                    Label(campus.title, systemImage: "mappin.and.ellipse")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(campus.title))
                        .accessibilityIdentifier("today.campus")
                }
                flow {
                    Label("离线可用", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityIdentifier("today.offline")
                    Label(weekTitle, systemImage: "calendar.badge.clock")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(weekTitle))
                        .accessibilityIdentifier("today.week")
                }
                .font(.subheadline.weight(.medium))
                .padding(12)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))

                Text("示例课表").font(.headline).accessibilityIdentifier("today.schedule")
                let courses = store.sampleCourses(for: campus)
                let columns = ScheduleParser.conflictColumnCounts(for: courses.map { ($0.startSection, $0.endSection) })
                ForEach(courses.indices, id: \.self) { index in
                    let course = courses[index]
                    flow {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("第 \(course.startSection)–\(course.endSection) 节")
                                .font(.subheadline.bold()).foregroundStyle(.tint)
                            if let time = store.period(for: course) {
                                Text(time).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(course.name).font(.headline)
                            Text(course.location).foregroundStyle(.secondary)
                            if columns[index] > 1 {
                                Label("时间冲突 · \(columns[index]) 门", systemImage: "clock.badge.exclamationmark")
                                    .font(.footnote)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("today.course.\(index)")
                }
                if let value = store.sampleGPA {
                    Text("示例 GPA  \(value.formatted(.number.precision(.fractionLength(2))))")
                        .font(.headline.monospacedDigit())
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityIdentifier("today.gpa")
                }
                Text("课程和绩点均为虚构示例，供离线体验。").font(.footnote).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("今日")
        .navigationBarTitleDisplayMode(.inline)
    }
}
