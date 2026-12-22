import XCTest
@testable import CollectorCore

final class StoreTests: XCTestCase {
    func testContextIsReusedIncludingEmptyURL() throws {
        let store = try Store.inMemory()
        let app = try store.appID(bundleID: "com.example.app", name: "App")
        XCTAssertEqual(try store.appID(bundleID: "com.example.app", name: "App"), app)
        let first = try store.contextID(appID: app, title: "Doc", url: "", domain: "")
        let second = try store.contextID(appID: app, title: "Doc", url: "", domain: "")
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first, try store.contextID(appID: app, title: "Doc", url: "https://a.dev/", domain: "a.dev"))
    }

    func testDuplicateTickIsIgnored() throws {
        let store = try Store.inMemory()
        let app = try store.appID(bundleID: "com.example.app", name: "App")
        let context = try store.contextID(appID: app, title: "", url: "", domain: "")
        let tick = Tick(ts: 100, utcOffset: 10_800, contextID: context, idleSeconds: 1, state: .active, mediaPlaying: false, micInUse: false, frame: .saved)
        XCTAssertTrue(try store.insertTick(tick))
        XCTAssertFalse(try store.insertTick(tick))
        XCTAssertEqual(try store.lastTickTS(), 100)
    }

    func testQuickNoteIsTimestampedAtSubmission() throws {
        let store = try Store.inMemory()
        try store.insertQuickNote("Обед", at: 1234)
        let rows = try store.db.query("SELECT kind, start_ts, end_ts, text, created_at FROM notes")
        XCTAssertEqual(rows.map(\.values), [[.text("quick"), .int(1234), .null, .text("Обед"), .int(1234)]])
    }

    func testDatabaseRejectsSecondOpenSpan() throws {
        let store = try Store.inMemory()
        try store.insertSpan(kind: .locked, contextID: nil, start: 0, end: 0, isOpen: true)
        XCTAssertThrowsError(try store.insertSpan(kind: .paused, contextID: nil, start: 10, end: 10, isOpen: true))
    }
}
