import Foundation
import WikiCore
import WikiContract

enum Campus: String, CaseIterable {
    case huangjiahu, qingshan
    var title: String { self == .huangjiahu ? "黄家湖" : "青山" }
}

@MainActor
final class AppStore {
    let diagnostics = DiagnosticsRingBuffer()
    let terms: TermsDocument?
    let now: Date
    let isUITest: Bool
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    #if DEBUG
    let channel = DiagnosticsEntry.Channel.debug
    #elseif PREVIEW_DIAGNOSTICS
    let channel = DiagnosticsEntry.Channel.preview
    #else
    let channel = DiagnosticsEntry.Channel.release
    #endif

    init(now: Date, isUITest: Bool = false, bundle: Bundle = .main) {
        self.now = now
        self.isUITest = isUITest
        if let url = bundle.url(forResource: "terms", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            terms = try? JSONDecoder().decode(TermsDocument.self, from: data)
        } else {
            terms = nil
        }
    }

    var teachingWeek: TeachingWeek {
        guard let terms else { return .outOfRange }
        return TeachingWeekCalculator.calculate(now: now, document: terms)
    }

    var sampleCourses: [LocalCourse] {
        guard let sections = ScheduleParser.parseSections("1-2，2-3"),
              let weeks = ScheduleParser.parseWeeks("1-16周") else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let day = (calendar.component(.weekday, from: now) + 5) % 7 + 1
        let names = ["高等数学", "设计导论"]
        return zip(names, sections).compactMap { name, range in
            guard let first = range.first, let last = range.last else { return nil }
            return try? LocalCourse(name: name, teacher: "示例教师", location: "示例教室 \(first)01",
                day: day, startSection: first, endSection: last, weeks: weeks, campus: "huangjiahu", note: "")
        }
    }

    var sampleGPA: Decimal? {
        GPACalculator.calculate([
            .init(code: "X", term: "2026-2027-1", credit: "2", point: "3.5"),
            .init(code: "Y", term: "2026-2027-1", credit: "1", point: "2")
        ], policy: .allAttempts)?.gpa
    }

    func logLaunch() async {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let commit = Bundle.main.object(forInfoDictionaryKey: "WikiCommit") as? String ?? ""
        let entry = DiagnosticsEntry(timestamp: now, appVersion: version, commitShort: commit,
            channel: channel, osVersion: "\(os.majorVersion).\(os.minorVersion)",
            action: .loadTerms, outcome: terms == nil ? .failure : .success, durationMs: 0,
            requestId: isUITest ? UUID(uuidString: "00000000-0000-4000-8000-000000000001")! : UUID())
        await diagnostics.append(entry)
    }
}
