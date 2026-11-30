import XCTest
@testable import CollectorCore

final class AbsencesTests: XCTestCase {
    private func span(_ kind: SpanKind, _ start: Int64, _ end: Int64) -> Span {
        Span(id: 0, kind: kind, contextID: nil, start: start, end: end, isOpen: false)
    }

    private func answer(_ start: Int64, _ end: Int64) -> Note {
        Note(id: 0, kind: .awayAnswer, start: start, end: end, text: "мыла посуду", createdAt: end)
    }

    func testAwayLockedAsleepChainIsOneQuestion() {
        let spans = [
            span(.active, 0, 1000),
            span(.away, 1000, 1300),
            span(.locked, 1300, 2000),
            span(.asleep, 2000, 5000),
            span(.locked, 5000, 5100),
            span(.active, 5100, 5200),
        ]
        XCTAssertEqual(Absences.pending(spans: spans, answers: []), [Absence(start: 1000, end: 5100)])
    }

    func testShortAbsenceIsNotAsked() {
        let spans = [span(.active, 0, 1000), span(.away, 1000, 1299), span(.active, 1299, 1400)]
        XCTAssertEqual(Absences.pending(spans: spans, answers: []), [])
    }

    func testAnsweredAbsenceIsNotAsked() {
        let spans = [span(.active, 0, 1000), span(.locked, 1000, 2000), span(.active, 2000, 2100)]
        XCTAssertEqual(Absences.pending(spans: spans, answers: [answer(1000, 2000)]), [])
    }

    func testOngoingAbsenceIsNotAskedYet() {
        let spans = [span(.active, 0, 1000), span(.locked, 1000, 5000)]
        XCTAssertEqual(Absences.pending(spans: spans, answers: []), [])
    }

    func testPauseIsNotAnAbsence() {
        let spans = [span(.active, 0, 1000), span(.paused, 1000, 5000), span(.active, 5000, 5100)]
        XCTAssertEqual(Absences.pending(spans: spans, answers: []), [])
    }
}
