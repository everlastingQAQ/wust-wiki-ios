import Foundation

/// The bundled projection and the legacy full index share the same schema.
public typealias CampusNativeBundle = NativeIndex

public struct NativeIndex: Codable, Sendable {
    public let times: [String: [[String]]]
    public let articles: [String: ArticleRef]
    public let homeEntries: [HomeEntry]
    public let places: [Place]
    public let navigation: [NavGroup]
    public let curricula: Curricula
    public let contests: [String: [Contest]]
    public let shortcuts: [NavLink]
    public let navigationIcons: NavIcons?
}

public struct ArticleRef: Codable, Sendable {
    public let title: String
    public let unlisted: Bool?
}

public struct HomeEntry: Codable, Sendable {
    public let title, icon, description, to: String
    public let pending: Bool?
}

public struct Place: Codable, Sendable, Identifiable {
    public let id, name, category, area, source: String
    public let label: String?
    public let coordinates: [Double]
    public let zoom: Double
}

public struct NavGroup: Codable, Sendable, Identifiable {
    public let id, title: String
    public let icon: String?
    public let links: [NavLink]
}

public struct NavLink: Codable, Sendable {
    public let title, icon, description, url: String
    public let keywords: [String]?
    public let source, note: String?
}

public struct NavIcons: Codable, Sendable {
    public let categoryIcons, assets: [String: String]
}

public struct Contest: Codable, Sendable {
    public let id, pdfPage, printedPage: Int
    public let name, level, host: String
    public let organizers: [String]
    public let ranked: Bool
    public let audience: String?
}

public struct Curricula: Codable, Sendable {
    public let checked: String
    public let records: [PlanRecord]
    public let collections: [PlanCollection]
}

public struct PlanRecord: Codable, Sendable, Identifiable {
    public let id, level, college, program, status, note: String
    public let sources: [String]
    public let documents: [PlanDocument]
}

public struct PlanDocument: Codable, Sendable {
    public let url, format, title, version, provenance, note: String
    public let sources: [String]
    public let page: Int?
}

public struct PlanCollection: Codable, Sendable {
    public let url, format, title, version, note: String
    public let sources: [String]
    public let schemes: [SchemePage]
}

public struct SchemePage: Codable, Sendable {
    public let program: String
    public let printedPage, pdfPage: Int
}

public typealias CurriculumManifest = [String: FileDigest]

public struct LabEntry: Codable, Sendable, Identifiable {
    public let id, name, qq, join, belong, tags, addr, github, website, plan, note: String
}

public struct BlogEntry: Codable, Sendable {
    public let archs: [String]
    public let author, title, desc, comment, grade, belong, tags, link, avatar, error, feed, github, qq: String
}
