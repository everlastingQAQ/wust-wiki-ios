import SwiftUI
import WikiContract

/// One chip for each teaching week, with a small timetable of that week. It opens under the title of 课表.
struct WeekStrip: View {
    let courses: [LocalCourse]
    let week: Int?
    let currentWeek: Int?
    let select: @MainActor (Int) -> Void
    @State private var position: Int?
    @Environment(\.pageMargin) private var margin
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(courses: [LocalCourse], week: Int?, currentWeek: Int?, select: @escaping @MainActor (Int) -> Void) {
        self.courses = courses
        self.week = week
        self.currentWeek = currentWeek
        self.select = select
        _position = State(initialValue: week ?? currentWeek)
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 6) {
                ForEach(LocalCourse.teachingWeeks, id: \.self) { number in chip(number) }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, margin, for: .scrollContent)
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $position, anchor: .center)
        .frame(height: WeekChip.size.height)
        .onChange(of: week) { _, next in
            guard let next else { return }
            withAnimation(reduceMotion ? nil : .snappy) { position = next }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("schedule.weekStrip")
    }

    private func chip(_ number: Int) -> some View {
        let map = WeekMap(week: number, courses: courses)
        return Button { select(number) } label: {
            WeekChip(number: number, map: map, selected: number == week, current: number == currentWeek)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("第 \(number) 周" + (number == currentWeek ? "，本周" : "")))
        .accessibilityValue(Text(map.hasLateLessons ? "第 10 节之后有课" : ""))
        .accessibilityAddTraits(number == week ? .isSelected : [])
        .accessibilityIdentifier("schedule.week.\(number)")
    }
}

private struct WeekChip: View {
    static let size = CGSize(width: 56, height: 68)

    let number: Int
    let map: WeekMap
    let selected, current: Bool

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 3) {
                if current {
                    Circle().fill(selected ? Palette.onTint : Palette.tint).frame(width: 5, height: 5)
                }
                Text("第 \(number) 周")
                    .font(.caption.weight(selected ? .semibold : .medium))
                    .monospacedDigit()
                    .foregroundStyle(selected ? Palette.onTint : Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(height: 16)
            .padding(.horizontal, 3)
            miniature
        }
        .padding(.top, 8)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .background(selected ? Palette.tintFill : Palette.inset,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// Seven days by five double periods, or six in the same height when a course is taught later.
    private var miniature: some View {
        Canvas { context, _ in
            let pitch = 30 / CGFloat(map.rows)
            for row in 1...map.rows {
                for day in 1...7 {
                    let taught = map.cells.contains(WeekMap.Cell(day: day, row: row))
                    let cell = CGRect(x: CGFloat(day - 1) * 6 + 0.5, y: CGFloat(row - 1) * pitch + 0.5,
                                      width: 5, height: pitch - 2)
                    context.fill(Path(roundedRect: cell, cornerRadius: 1.2), with: .color(color(taught)))
                }
            }
        }
        .frame(width: 42, height: 29)
        .accessibilityHidden(true)
    }

    private func color(_ taught: Bool) -> Color {
        if selected { return Palette.onTint.opacity(taught ? 1 : 0.28) }
        return taught ? Palette.tint : Palette.ink.opacity(0.13)
    }
}
