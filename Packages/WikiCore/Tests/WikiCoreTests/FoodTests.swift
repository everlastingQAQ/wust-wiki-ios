import Foundation
import WikiContract
import WikiCore
import XCTest

final class FoodTests: XCTestCase {
    private let uuid = "00000000-0000-4000-8000-000000000001"

    func testPublicRoutesOnly() throws {
        let routes: [(FoodEndpoint, String)] = [
            (.canteens, "canteens"),
            (.stalls(canteenId: "North_2-1"), "stalls/feed?canteenId=North_2-1"),
            (.dishes(stallId: "42"), "stalls/42/dishes"),
            (.dish(id: "sample"), "dishes/sample"),
            (.media(id: uuid, size: .thumbnail), "media/\(uuid)/thumbnail"),
            (.media(id: uuid, size: .medium), "media/\(uuid)/medium")
        ]
        for (endpoint, suffix) in routes {
            XCTAssertEqual(endpoint.method, "GET")
            XCTAssertEqual(try endpoint.url().absoluteString, "https://wiki.wustacm.com/api/food/" + suffix)
            XCTAssertEqual(endpoint.timeout, suffix.hasPrefix("media/") ? 20 : 8)
        }
        XCTAssertNoThrow(try FoodEndpoint.dish(id: String(repeating: "x", count: 160)).url())
        for id in ["", "..", "a/b", "n?", "n#1", "食堂", "%2f", "n\n", "n x", String(repeating: "a", count: 161)] {
            for endpoint in [FoodEndpoint.stalls(canteenId: id), .dishes(stallId: id), .dish(id: id)] {
                XCTAssertThrowsError(try endpoint.url()) {
                    XCTAssertEqual($0 as? FoodEndpoint.Failure, .invalidID)
                }
            }
        }
        for id in [String(repeating: "f", count: 36), "bad", uuid + "/raw", uuid + "\n"] {
            XCTAssertThrowsError(try FoodEndpoint.media(id: id, size: .medium).url())
        }
        for path in ["", "../canteens", "dishes/a/comments", "comments/feed", "reputation",
                     "https://example.org", "stalls/a", "/canteens", "media/\(uuid)/raw"] {
            XCTAssertThrowsError(try FoodEndpoint.url(path: path))
        }
        XCTAssertThrowsError(try FoodEndpoint.url(path: "canteens", method: "POST")) {
            XCTAssertEqual($0 as? FoodEndpoint.Failure, .methodNotAllowed)
        }
    }

    func testQueryAllowlistAndLimits() {
        let id = URLQueryItem(name: "canteenId", value: "abc")
        XCTAssertThrowsError(try FoodEndpoint.url(path: "canteens", query: [id]))
        for query in [[], [id, id], [URLQueryItem(name: "limit", value: "3")],
                      [URLQueryItem(name: "canteenId", value: String(repeating: "x", count: 513))],
                      Array(repeating: id, count: 200)] {
            XCTAssertThrowsError(try FoodEndpoint.url(path: "stalls/feed", query: query)) {
                XCTAssertEqual($0 as? FoodEndpoint.Failure, .invalidQuery)
            }
        }
    }

    @MainActor
    func testMockServiceWithoutNetwork() async throws {
        let decoder = JSONDecoder()
        let canteen = try decoder.decode(FoodCanteen.self, from: Data(#"{"id":"a","name":"示例"}"#.utf8))
        let stall = try decoder.decode(FoodStall.self, from: Data(#"{"id":"b","name":"档口"}"#.utf8))
        let dish = try decoder.decode(FoodDish.self, from: Data(#"{"id":"c","name":"菜品","price":2.5}"#.utf8))
        let service: any FoodServiceProtocol = MockFoodService(canteens: [canteen], stalls: ["a": [stall]],
                                                               dishes: ["b": [dish]])
        let canteens = try await service.fetchCanteens()
        let stalls = try await service.fetchStalls(canteenId: "a")
        let dishes = try await service.fetchDishes(stallId: "b")
        let detail = try await service.fetchDish(id: "c")
        XCTAssertEqual(canteens.first?.id, "a")
        XCTAssertEqual(stalls.first?.id, "b")
        XCTAssertEqual(dishes.first?.id, "c")
        XCTAssertEqual(detail.price, 2.5)
    }
}
