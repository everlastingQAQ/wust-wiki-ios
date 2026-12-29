import SwiftUI
import WikiContract
import WikiCore

struct WeekGridView: View {
    let days: [ScheduleDay]
    let campusTimes: [[String]]
    let availableWidth: CGFloat
    let today: Int?
    @Binding var route: ScheduleRoute?
    @ScaledMetric(relativeTo: .caption) private var rowHeight: CGFloat = 58
    @ScaledMetric(relativeTo: .caption) private var railWidth: CGFloat = 46
    @ScaledMetric(relativeTo: .caption) private var tileWidth: CGFloat = 48
    private let heading: CGFloat = 34

    private var sectionCount: Int { max(10, days.flatMap(\.lessons).map(\.course.endSection).max() ?? 10) }

    var body: some View {
        let count = sectionCount
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                Text("节次").font(.caption).foregroundStyle(.secondary).frame(height: heading)
                ForEach(1...count, id: \.self) { section in
                    VStack(spacing: 3) {
                        Text("\(section)").font(.subheadline.weight(.semibold))
                        if section <= campusTimes.count, let start = campusTimes[section - 1].first {
                            Text(start).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .frame(height: rowHeight)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(width: railWidth)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(days) { day in
                        column(day, count: count)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        .frame(height: heading + CGFloat(count) * rowHeight)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("schedule.grid")
    }

    private func column(_ day: ScheduleDay, count: Int) -> some View {
        let peak = day.lessons.map(\.columnCount).max() ?? 1
        // Grow busy days horizontally instead of reducing a conflicting tile below a usable width.
        let width = max((availableWidth - railWidth) / 7, max(48, tileWidth) * CGFloat(peak))
        return VStack(spacing: 0) {
            Text(day.title)
                .font(.subheadline.weight(today == day.id ? .bold : .medium))
                .foregroundStyle(today == day.id ? Color.accentColor : Color.primary)
                .frame(height: heading)
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(1...count, id: \.self) { _ in
                        Rectangle()
                            .fill(today == day.id ? Color.accentColor.opacity(0.06) : Color(uiColor: .secondarySystemGroupedBackground))
                            .frame(width: width - 2, height: rowHeight - 2)
                            .padding(1)
                    }
                }
                ForEach(day.lessons) { lesson in
                    let laneWidth = width / CGFloat(lesson.columnCount)
                    let height = rowHeight * CGFloat(lesson.course.endSection - lesson.course.startSection + 1)
                    tile(lesson, width: laneWidth, height: height)
                        .offset(x: CGFloat(lesson.column) * laneWidth, y: CGFloat(lesson.course.startSection - 1) * rowHeight)
                }
            }
        }
        .frame(width: width)
    }

    private func tile(_ lesson: ScheduledLesson, width: CGFloat, height: CGFloat) -> some View {
        let course = lesson.course
        let conflict = lesson.hasConflict ? "，时间冲突，共 \(lesson.columnCount) 门" : ""
        return Button { route = .detail(course) } label: {
            VStack(alignment: .leading, spacing: 4) {
                if lesson.hasConflict {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .accessibilityHidden(true)
                }
                Text((course.source == .schoolSynced ? "教务 · " : "") + course.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(height > rowHeight ? 4 : 2)
                    .layoutPriority(1)
                if height > rowHeight, !course.location.isEmpty {
                    Text(course.location).font(.caption2).lineLimit(2)
                }
            }
            .padding(4)
            .frame(width: width - 4, height: height - 4, alignment: .topLeading)
            .background(course.color.opacity(0.19), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(2)
        .accessibilityLabel(Text("\(course.dayTitle)，\(course.sectionsText)，\(course.name)，\(course.sourceTitle)，\(course.location)\(conflict)"))
        .accessibilityHint("查看课程详情")
        .accessibilityIdentifier("schedule.tile.\(course.day).\(course.startSection).\(lesson.column)")
    }
}
