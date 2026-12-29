import XCTest
import WikiCore
import WikiContract
@testable import WUSTWiki

final class AppTests: XCTestCase {
    @MainActor
    func testOfflineStore() async throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-07T09:00:00+08:00"))
        let store = AppStore(now: now, isUITest: true)
        XCTAssertEqual(store.terms?.terms.count, 2)
        XCTAssertEqual(store.teachingWeek, .unconfirmed(termId: "2026-2027-1"))
        XCTAssertEqual(store.sampleCourses.map(\.day), [1, 1])
        XCTAssertEqual(store.sampleCourses.first?.campus, Campus.huangjiahu.rawValue)
        XCTAssertEqual(store.sampleGPA, 3)
        await store.logLaunch()
        let entries = await store.diagnostics.entries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.outcome, .success)
        XCTAssertEqual(entries.first?.channel, store.channel)
        XCTAssertEqual(entries.first?.action, .loadTerms)
    }
}
