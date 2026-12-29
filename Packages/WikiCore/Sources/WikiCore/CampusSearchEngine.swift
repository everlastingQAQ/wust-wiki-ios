import Foundation
import WikiContract

/// A contest's source ID is only unique within a single edition.
public struct ContestListing: Sendable, Identifiable {
    public let year: String
    public let contest: Contest
    public var id: String { "\(year)-\(contest.id)" }

    public init(year: String, contest: Contest) {
        self.year = year
        self.contest = contest
    }
}

public struct CampusSearchResult: Identifiable, Sendable {
    public enum Destination: Sendable {
        case guide(GuideDocument)
        case navigation(NavLink)
        case record(PlanRecord)
        case collection(PlanCollection)
        case contest(ContestListing)
        case major(MajorCollege, MajorItem?)
        case place(Place)
        case lab(LabEntry)
        case blog(BlogEntry)
    }

    public let id, title, subtitle: String
    public let destination: Destination
}

public enum CampusSection: String, Sendable, CaseIterable {
    case guides, navigation, curricula, contests, majors, places, coder
}

public struct CampusSearchGroup: Identifiable, Sendable {
    public let id: CampusSection
    public let results: [CampusSearchResult]
}

/// Normalize once when the snapshot is loaded. Use source order to break ties.
public struct CampusSearchEngine: Sendable {
    private struct Entry: Sendable {
        let result: CampusSearchResult
        let title, keywords, body: String

        func score(for term: String) -> Int? {
            if title == term { return 0 }
            if title.hasPrefix(term) { return 1 }
            if title.contains(term) { return 2 }
            if keywords.contains(term) { return 3 }
            if body.contains(term) { return 4 }
            return nil
        }
    }

    private var entries: [CampusSection: [Entry]] = [:]

    public static func normalize(_ value: String) -> String {
        value.lowercased().filter { !$0.isWhitespace }
    }

    public static func matches(_ query: String, in fields: String...) -> Bool {
        let term = normalize(query)
        return term.isEmpty || fields.contains { normalize($0).contains(term) }
    }

    public static func navigationURL(_ raw: String) -> URL? {
        let blocked = ["/tools/dorm", "/services/laundry", "/services/shuttle"]
        let address = raw.hasPrefix("/") ? "https://wiki.wustacm.com" + raw : raw
        guard !raw.hasPrefix("//"), let url = ContractValidator.safeHTTPSURL(address) else { return nil }
        if url.host?.lowercased() == "wiki.wustacm.com" {
            guard let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.path,
                  !path.hasPrefix("//"), !path.components(separatedBy: "/").contains(".."),
                  !blocked.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) else { return nil }
        }
        return url
    }

    public init(native: CampusNativeBundle, guides: GuideBundle, majors: MajorsBundle, coder: CoderBundle) {
        for guide in guides.guides {
            var body: [String] = []
            for block in guide.blocks {
                body.append(contentsOf: [block.title, block.text].compactMap { $0 })
                body.append(contentsOf: block.items ?? [])
                body.append(contentsOf: block.columns ?? [])
                body.append(contentsOf: (block.rows ?? []).joined())
            }
            add(.guides, guide.route, guide.title, guide.description, .guide(guide),
                keywords: [guide.sourceTitle], body: body)
        }
        for group in native.navigation {
            for link in group.links where Self.navigationURL(link.url) != nil {
                add(.navigation, "nav-\(link.url)", link.title, link.description, .navigation(link),
                    keywords: [group.title] + (link.keywords ?? []), body: [link.note ?? "", link.url])
            }
        }
        for record in native.curricula.records {
            let descriptions = record.documents.map { "\($0.title)|\($0.version)|\($0.provenance)" }
            add(.curricula, record.id, record.program, "\(record.level) · \(record.college)", .record(record),
                keywords: [record.college, record.level], body: [record.status, record.note] + descriptions)
        }
        for collection in native.curricula.collections {
            add(.curricula, collection.url, collection.title, collection.version, .collection(collection),
                keywords: collection.schemes.map(\.program), body: [collection.note])
        }
        for year in native.contests.keys.sorted(by: >) {
            for item in native.contests[year] ?? [] {
                let listing = ContestListing(year: year, contest: item)
                add(.contests, listing.id, item.name, "\(year) · \(item.level)", .contest(listing),
                    keywords: [year, item.level] + item.organizers, body: [item.host, item.audience ?? ""])
            }
        }
        for college in majors.colleges {
            add(.majors, college.id, college.name, college.address, .major(college, nil),
                keywords: [college.location, college.teachingBuilding ?? ""])
            for (index, item) in college.majors.enumerated() {
                add(.majors, "\(college.id)-\(index)", item.name, college.name, .major(college, item),
                    keywords: [item.tags, college.name])
            }
        }
        for place in native.places {
            add(.places, place.id, place.name, "\(place.area) · \(place.category)", .place(place),
                keywords: [place.label ?? "", place.area, place.category])
        }
        for lab in coder.labs {
            add(.coder, lab.id, lab.name, lab.belong.isEmpty ? lab.tags : lab.belong, .lab(lab),
                keywords: [lab.tags, lab.id], body: [lab.addr, lab.note])
        }
        for blog in coder.blogs {
            add(.coder, blog.link, blog.title, blog.desc, .blog(blog),
                keywords: [blog.author, blog.tags] + blog.archs, body: [blog.comment])
        }
    }

    private mutating func add(_ section: CampusSection, _ id: String, _ title: String, _ subtitle: String,
                              _ destination: CampusSearchResult.Destination,
                              keywords: [String] = [], body: [String] = []) {
        let item = CampusSearchResult(id: id, title: title, subtitle: subtitle, destination: destination)
        entries[section, default: []].append(Entry(result: item, title: Self.normalize(title),
            keywords: Self.normalize(keywords.joined(separator: "|")),
            body: Self.normalize(([subtitle] + body).joined(separator: "|"))))
    }

    public func search(_ query: String) -> [CampusSearchGroup] {
        let term = Self.normalize(query)
        guard !term.isEmpty else { return [] }
        return CampusSection.allCases.compactMap { section in
            let matches = results(in: section, normalized: term)
            return matches.isEmpty ? nil : CampusSearchGroup(id: section, results: matches)
        }
    }

    /// Directory screens use the same matching rules; an empty filter lists every entry.
    public func results(in section: CampusSection, query: String = "") -> [CampusSearchResult] {
        results(in: section, normalized: Self.normalize(query))
    }

    private func results(in section: CampusSection, normalized term: String) -> [CampusSearchResult] {
        let candidates = entries[section] ?? []
        if term.isEmpty { return candidates.map(\.result) }
        var buckets = [[CampusSearchResult]](repeating: [], count: 5)
        for entry in candidates {
            if let score = entry.score(for: term) { buckets[score].append(entry.result) }
        }
        return buckets.flatMap { $0 }
    }
}
