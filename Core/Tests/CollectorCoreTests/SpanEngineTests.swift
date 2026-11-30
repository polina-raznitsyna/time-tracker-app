import XCTest
@testable import CollectorCore

final class SpanEngineTests: XCTestCase {
    private var store: Store!
    private var engine: SpanEngine!
    private var contextA: Int64 = 0
    private var contextB: Int64 = 0

    override func setUpWithError() throws {
        store = try Store.inMemory()
        engine = SpanEngine(store: store)
        let app = try store.appID(bundleID: "com.example.app", name: "App")
        contextA = try store.contextID(appID: app, title: "A", url: "", domain: "")
        contextB = try store.contextID(appID: app, title: "B", url: "", domain: "")
    }

    /// Время в тестах: часы, минуты, секунды одного дня.
    private func t(_ h: Int64, _ m: Int64, _ s: Int64 = 0) -> Int64 { h * 3600 + m * 60 + s }

    private func tick(_ ts: Int64, _ state: TickState = .active, context: Int64? = nil, idle: Int64 = 0) throws {
        try engine.applyTick(ts: ts, state: state, contextID: context ?? contextA, idleSeconds: idle)
        try assertInvariants()
    }

    /// Активные тики каждые 10 с с `from` по `to` включительно.
    private func activeTicks(from: Int64, to: Int64, context: Int64? = nil) throws {
        for ts in stride(from: from, through: to, by: 10) {
            try tick(ts, context: context)
        }
    }

    private func spans() throws -> [Span] { try store.spans(since: Int64.min) }

    private func summary() throws -> [String] {
        try spans().map { "\($0.kind.rawValue) \($0.start)-\($0.end)" }
    }

    private func assertInvariants(file: StaticString = #filePath, line: UInt = #line) throws {
        let all = try spans()
        XCTAssertLessThanOrEqual(all.filter(\.isOpen).count, 1, "more than one open span", file: file, line: line)
        for (left, right) in zip(all, all.dropFirst()) {
            XCTAssertLessThanOrEqual(left.end, right.start, "overlap: \(left) / \(right)", file: file, line: line)
        }
        for span in all {
            XCTAssertLessThanOrEqual(span.start, span.end, file: file, line: line)
        }
    }

    func testIdleRollsBackToLastInput() throws {
        try activeTicks(from: t(14, 0), to: t(14, 5, 10))
        try tick(t(14, 5, 20), .away, idle: 120)
        XCTAssertEqual(try summary(), ["active \(t(14, 0))-\(t(14, 3, 20))", "away \(t(14, 3, 20))-\(t(14, 5, 30))"])
    }

    func testIdleRollbackRemovesWindowChangeWithoutInput() throws {
        try activeTicks(from: t(14, 0), to: t(14, 3, 50), context: contextA)
        try activeTicks(from: t(14, 4), to: t(14, 5, 10), context: contextB)
        try tick(t(14, 5, 20), .away, idle: 120)
        XCTAssertEqual(try summary(), ["active \(t(14, 0))-\(t(14, 3, 20))", "away \(t(14, 3, 20))-\(t(14, 5, 30))"])
    }

    func testVideoEndingDoesNotEraseWatching() throws {
        try activeTicks(from: t(14, 0), to: t(14, 1, 50))
        for ts in stride(from: t(14, 2), through: t(14, 29, 50), by: 10) {
            try tick(ts, .passive, idle: ts - t(14, 0))
        }
        try tick(t(14, 30), .away, idle: 1800)
        XCTAssertEqual(try summary(), [
            "active \(t(14, 0))-\(t(14, 2))",
            "passive \(t(14, 2))-\(t(14, 30))",
            "away \(t(14, 30))-\(t(14, 30, 10))",
        ])
    }

    func testFirstTickAfterSleepDoesNotRollIntoSleep() throws {
        try engine.hold(.asleep, at: t(1, 0))
        try engine.release(.asleep, at: t(9, 0))
        try tick(t(9, 0, 10), .away, idle: 30_000)
        XCTAssertEqual(try summary(), ["asleep \(t(1, 0))-\(t(9, 0))", "away \(t(9, 0))-\(t(9, 0, 20))"])
    }

    func testTouchDuringIdleKeepsAwayChain() throws {
        try activeTicks(from: t(14, 0), to: t(14, 5, 10))
        for ts in stride(from: t(14, 5, 20), through: t(14, 20), by: 10) {
            try tick(ts, .away, idle: ts - t(14, 3, 20))
        }
        // Касание в 14:20:05, потом снова тишина до порога.
        for ts in stride(from: t(14, 20, 10), through: t(14, 22), by: 10) {
            try tick(ts, .active, idle: ts - t(14, 20, 5))
        }
        try tick(t(14, 22, 10), .away, idle: 125)
        XCTAssertEqual(try summary(), [
            "active \(t(14, 0))-\(t(14, 3, 20))",
            "away \(t(14, 3, 20))-\(t(14, 20, 10))",
            "away \(t(14, 20, 10))-\(t(14, 22, 20))",
        ])
    }

    func testLockBetweenTicksCutsActive() throws {
        try activeTicks(from: t(13, 59), to: t(14, 0))
        try engine.hold(.locked, at: t(14, 0, 3))
        try assertInvariants()
        XCTAssertEqual(try summary(), ["active \(t(13, 59))-\(t(14, 0, 3))", "locked \(t(14, 0, 3))-\(t(14, 0, 3))"])
        XCTAssertEqual(try store.openSpan()?.kind, .locked)
    }

    func testGapBetweenTicksStaysAGap() throws {
        try activeTicks(from: t(13, 59), to: t(14, 0))
        try tick(t(14, 5))
        XCTAssertEqual(try summary(), ["active \(t(13, 59))-\(t(14, 0, 10))", "active \(t(14, 5))-\(t(14, 5, 10))"])
    }

    func testCrashWhileLockedKeepsLastConfirmedMoment() throws {
        try engine.hold(.locked, at: t(22, 0))
        try engine.hold(.locked, at: t(23, 59, 50))
        try store.closeOpenSpans()
        XCTAssertEqual(try summary(), ["locked \(t(22, 0))-\(t(23, 59, 50))"])
        XCTAssertNil(try store.openSpan())
    }

    func testUnlockStitchesNextActiveSpan() throws {
        try activeTicks(from: t(10, 0), to: t(10, 1))
        try engine.hold(.locked, at: t(10, 1, 5))
        try engine.release(.locked, at: t(10, 30, 2))
        try tick(t(10, 30, 10))
        XCTAssertEqual(try summary(), [
            "active \(t(10, 0))-\(t(10, 1, 5))",
            "locked \(t(10, 1, 5))-\(t(10, 30, 2))",
            "active \(t(10, 30, 2))-\(t(10, 30, 20))",
        ])
    }

    func testAwayIgnoresWindowTitleChanges() throws {
        try activeTicks(from: t(14, 0), to: t(14, 2))
        try tick(t(14, 2, 10), .away, context: contextA, idle: 130)
        try tick(t(14, 2, 20), .away, context: contextB, idle: 140)
        try tick(t(14, 2, 30), .away, context: contextA, idle: 150)
        let away = try spans().filter { $0.kind == .away }
        XCTAssertEqual(away.count, 1)
        XCTAssertNil(away.first?.contextID)
    }
}
