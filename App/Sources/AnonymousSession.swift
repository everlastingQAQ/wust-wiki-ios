import Foundation
import WikiContract
import WikiCore

/// A fixed origin and redirect refusal keep every request on the reviewed routes.
private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum AnonymousSession {
    static let food = make(timeout: 8)
    static let media = make(timeout: 20)
    static let curricula = make(timeout: 300)

    private static func make(timeout: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = min(timeout, 30)
        configuration.timeoutIntervalForResource = timeout
        configuration.httpAdditionalHeaders = ["Cache-Control": "no-store"]
        return URLSession(configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil)
    }
}

struct LiveFoodService: FoodServiceProtocol {
    private func read(_ endpoint: FoodEndpoint, image: Bool = false) async throws -> Data {
        let url = try endpoint.url()
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: endpoint.timeout)
        request.httpMethod = endpoint.method
        request.setValue(image ? "image/*" : "application/json", forHTTPHeaderField: "Accept")
        let session = image ? AnonymousSession.media : AnonymousSession.food
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == url,
              data.count <= (image ? 8_000_000 : 2_000_000),
              http.mimeType?.hasPrefix(image ? "image/" : "application/json") == true else {
            throw FoodEndpoint.Failure.invalidResponse
        }
        return data
    }

    private func fetch<T: Codable & Sendable>(_ endpoint: FoodEndpoint, as type: T.Type) async throws -> T {
        let raw = try await read(endpoint)
        let envelope = try JSONDecoder().decode(FoodEnvelope<T>.self, from: raw)
        if let error = envelope.error { throw error }
        guard let data = envelope.data else { throw FoodEndpoint.Failure.invalidResponse }
        return data
    }

    private func unique<T: Identifiable>(_ items: [T]) -> [T] where T.ID == String {
        var ids: Set<String> = []
        return items.filter { FoodEndpoint.isValidID($0.id) && ids.insert($0.id).inserted }
    }

    func fetchCanteens() async throws -> [FoodCanteen] {
        let items = try await fetch(.canteens, as: [FoodCanteen].self)
        return unique(items.filter { !$0.name.isEmpty })
    }

    func fetchStalls(canteenId: String) async throws -> [FoodStall] {
        let items = try await fetch(.stalls(canteenId: canteenId), as: [FoodStall].self)
        return unique(items.filter { !$0.name.isEmpty && ($0.canteenId == nil || $0.canteenId == canteenId) })
    }

    func fetchDishes(stallId: String) async throws -> [FoodDish] {
        let items = try await fetch(.dishes(stallId: stallId), as: [FoodDish].self)
        return unique(items.filter { !$0.name.isEmpty && ($0.stallId == nil || $0.stallId == stallId) })
    }

    func fetchDish(id: String) async throws -> FoodDish {
        let value = try await fetch(.dish(id: id), as: FoodDish.self)
        guard value.id == id, !value.name.isEmpty else { throw FoodEndpoint.Failure.invalidResponse }
        return value
    }

    func fetchMedia(id: String, size: FoodEndpoint.MediaSize) async throws -> Data {
        try await read(.media(id: id, size: size), image: true)
    }
}
