import Foundation
import WikiContract

/// Only the anonymous, read-only subset used by the M1 browser.
public enum FoodEndpoint: Sendable {
    public enum MediaSize: String, Sendable { case thumbnail, medium }
    public enum Failure: Error, Equatable, Sendable {
        case methodNotAllowed, invalidPath, invalidID, invalidQuery, invalidResponse
    }

    case canteens
    case stalls(canteenId: String)
    case dishes(stallId: String)
    case dish(id: String)
    case media(id: String, size: MediaSize)

    public var method: String { "GET" }
    public var timeout: TimeInterval {
        if case .media = self { return 20 }
        return 8
    }

    public func url() throws -> URL {
        switch self {
        case .canteens:
            return try Self.url(path: "canteens")
        case .stalls(let id):
            return try Self.url(path: "stalls/feed", query: [URLQueryItem(name: "canteenId", value: id)])
        case .dishes(let id):
            guard Self.isValidID(id) else { throw Failure.invalidID }
            return try Self.url(path: "stalls/\(id)/dishes")
        case .dish(let id):
            guard Self.isValidID(id) else { throw Failure.invalidID }
            return try Self.url(path: "dishes/\(id)")
        case .media(let id, let size):
            guard Self.isMediaID(id) else { throw Failure.invalidID }
            return try Self.url(path: "media/\(id)/\(size.rawValue)")
        }
    }

    public static func isValidID(_ id: String) -> Bool {
        (1...160).contains(id.utf8.count) && id.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil
    }

    private static func isMediaID(_ id: String) -> Bool {
        id.utf8.count == 36 && UUID(uuidString: id) != nil
    }

    public static func url(path: String, query: [URLQueryItem] = [], method: String = "GET") throws -> URL {
        guard method == "GET" else { throw Failure.methodNotAllowed }
        guard query.allSatisfy({ ($0.value?.utf16.count ?? 0) <= 512 }) else { throw Failure.invalidQuery }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "wiki.wustacm.com"
        parts.path = "/api/food/" + path
        if !query.isEmpty {
            parts.queryItems = query
            guard let encoded = parts.percentEncodedQuery, encoded.utf8.count + 1 <= 2048 else {
                throw Failure.invalidQuery
            }
        }
        if path == "stalls/feed" {
            guard query.count == 1, query[0].name == "canteenId",
                  let id = query[0].value else { throw Failure.invalidQuery }
            guard isValidID(id) else { throw Failure.invalidID }
        } else {
            guard query.isEmpty else { throw Failure.invalidQuery }
            let pieces = path.components(separatedBy: "/")
            if pieces.count == 3, pieces[0] == "media", MediaSize(rawValue: pieces[2]) != nil {
                guard isMediaID(pieces[1]) else { throw Failure.invalidID }
            } else if (pieces.count == 3 && pieces[0] == "stalls" && pieces[2] == "dishes")
                        || (pieces.count == 2 && pieces[0] == "dishes") {
                guard isValidID(pieces[1]) else { throw Failure.invalidID }
            } else if path != "canteens" {
                throw Failure.invalidPath
            }
        }
        guard let url = parts.url else { throw Failure.invalidPath }
        return url
    }
}

public protocol FoodServiceProtocol: Sendable {
    func fetchCanteens() async throws -> [FoodCanteen]
    func fetchStalls(canteenId: String) async throws -> [FoodStall]
    func fetchDishes(stallId: String) async throws -> [FoodDish]
    func fetchDish(id: String) async throws -> FoodDish
    func fetchMedia(id: String, size: FoodEndpoint.MediaSize) async throws -> Data
}

/// Local-only service for deterministic previews and tests.
public struct MockFoodService: FoodServiceProtocol {
    public let canteens: [FoodCanteen]
    public let stalls: [String: [FoodStall]]
    public let dishes: [String: [FoodDish]]
    public let media: [String: Data]

    public init(canteens: [FoodCanteen] = [], stalls: [String: [FoodStall]] = [:],
                dishes: [String: [FoodDish]] = [:], media: [String: Data] = [:]) {
        self.canteens = canteens
        self.stalls = stalls
        self.dishes = dishes
        self.media = media
    }

    public func fetchCanteens() async throws -> [FoodCanteen] { canteens }
    public func fetchStalls(canteenId: String) async throws -> [FoodStall] { stalls[canteenId] ?? [] }
    public func fetchDishes(stallId: String) async throws -> [FoodDish] { dishes[stallId] ?? [] }

    public func fetchDish(id: String) async throws -> FoodDish {
        guard let item = dishes.values.joined().first(where: { $0.id == id }) else {
            throw FoodEndpoint.Failure.invalidResponse
        }
        return item
    }

    public func fetchMedia(id: String, size: FoodEndpoint.MediaSize) async throws -> Data {
        guard let data = media[id] else { throw FoodEndpoint.Failure.invalidResponse }
        return data
    }
}
