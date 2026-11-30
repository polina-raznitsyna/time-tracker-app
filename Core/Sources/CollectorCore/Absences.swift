import Foundation

/// Неотвеченные отсутствия для вопроса «что делала». Нигде не хранятся, считаются из отрезков и заметок.
public enum Absences {
    static let kinds: Set<SpanKind> = [.away, .locked, .asleep]

    /// Склеивает подряд идущие `away`, `locked`, `asleep` в отсутствия. Оставляет законченные
    /// (после них уже есть другой отрезок), не короче порога и без ответа.
    public static func pending(spans: [Span], answers: [Note], minimum: Int64 = Constants.absenceQuestionThreshold) -> [Absence] {
        var finished: [Absence] = []
        var current: Absence?

        for span in spans.sorted(by: { $0.start < $1.start }) {
            if kinds.contains(span.kind) {
                if var chain = current, span.start - chain.end <= Constants.gapTolerance {
                    chain.end = max(chain.end, span.end)
                    current = chain
                } else {
                    if let chain = current { finished.append(chain) }
                    current = Absence(start: span.start, end: span.end)
                }
            } else if let chain = current {
                finished.append(chain)
                current = nil
            }
        }

        return finished.filter { absence in
            absence.end - absence.start >= minimum && !answers.contains { note in
                note.start < absence.end && (note.end ?? note.start) > absence.start
            }
        }
    }
}
