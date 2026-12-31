import Foundation

/// The sections of 首页 in the Android app's order.
enum HomeSection: String, CaseIterable, Identifiable {
    case timetable
    /// Keeps its place between 今日课表 and 学习. The school sync has no exam data yet, so it stays hidden.
    case exams
    case study, life

    var id: String { rawValue }
    var isAvailable: Bool { self != .exams }
    var title: String {
        switch self {
        case .timetable: "今日课表"
        case .exams: "考试"
        case .study: "学习"
        case .life: "生活"
        }
    }
}

/// What 编辑首页 changes. Stored as one short string, "timetable,exams,study,-life,clock".
/// A minus hides a section or the clock.
struct HomeLayout: RawRepresentable, Equatable {
    private(set) var order = HomeSection.allCases
    var hidden: Set<HomeSection> = []
    var showsClock = true

    init() {}

    init(rawValue: String) {
        var order: [HomeSection] = []
        for part in rawValue.split(separator: ",") {
            let isHidden = part.hasPrefix("-")
            let name = String(isHidden ? part.dropFirst() : part)
            if name == "clock" { showsClock = !isHidden }
            guard let section = HomeSection(rawValue: name), !order.contains(section) else { continue }
            order.append(section)
            if isHidden { hidden.insert(section) }
        }
        // A section added by a later version takes its usual place.
        for (index, section) in HomeSection.allCases.enumerated() where !order.contains(section) {
            let before = HomeSection.allCases[..<index].last { order.contains($0) }
            order.insert(section, at: before.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
        }
        self.order = order
    }

    var rawValue: String {
        (order.map { (hidden.contains($0) ? "-" : "") + $0.rawValue } + [showsClock ? "clock" : "-clock"])
            .joined(separator: ",")
    }

    /// The rows of 编辑首页.
    var editable: [HomeSection] { order.filter(\.isAvailable) }
    var visible: [HomeSection] { editable.filter { !hidden.contains($0) } }

    /// `source` and `destination` count within `editable`, as `onMove` reports them.
    mutating func move(from source: IndexSet, to destination: Int) {
        var next = editable
        let moved = source.map { next[$0] }
        let end = destination - source.filter { $0 < destination }.count
        next.removeAll { moved.contains($0) }
        next.insert(contentsOf: moved, at: end)
        for section in order where !section.isAvailable {
            let before = order[..<(order.firstIndex(of: section) ?? 0)].last
            next.insert(section, at: before.flatMap { next.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
        }
        order = next
    }
}
