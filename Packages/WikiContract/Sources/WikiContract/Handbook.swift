import Foundation

public struct GuideBundle: Codable, Sendable {
    public let guides: [GuideDocument]
}

public struct GuideDocument: Codable, Sendable, Identifiable {
    public var id: String { route }
    public let route, title, sourceTitle, description, sourceURL: String
    public let updated: String?
    public let blocks: [GuideBlock]
}

public struct GuideBlock: Codable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case heading, paragraph, bulletList, callout, table, linkCard, webFallback
    }

    public let kind: Kind
    public let text, title, tone, url: String?
    public let level: Int?
    public let ordered: Bool?
    public let items, columns: [String]?
    public let rows: [[String]]?
}

public struct MajorsBundle: Codable, Sendable {
    public let colleges: [MajorCollege]
}

public struct MajorCollege: Codable, Sendable, Identifiable {
    public let id, name, address, location, locationSource, website: String
    public let locationLabel, teachingBuilding, teachingBuildingLabel: String?
    public let majors: [MajorItem]
}

public struct MajorItem: Codable, Sendable {
    public let name, tags, url, label: String
}

public struct CoderBundle: Codable, Sendable {
    public let labs: [LabEntry]
    public let blogs: [BlogEntry]
}
