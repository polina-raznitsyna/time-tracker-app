import Foundation

/// Ведёт ленту отрезков в `spans` на каждом тике и системном событии.
///
/// Инварианты: отрезки не перекрываются, открытый отрезок один, соседние отрезки
/// без дыры стыкуются точно. `end_ts` открытого отрезка это последний момент,
/// который сборщик подтвердил, поэтому после сбоя достаточно снять `is_open`.
///
/// Вызывать внутри транзакции: читатель снаружи не должен видеть промежуточное состояние.
public struct SpanEngine {
    public let store: Store
    private let step = Constants.tickInterval
    private let gap = Constants.gapTolerance

    public init(store: Store) {
        self.store = store
    }

    /// Тик в рабочем режиме. У `away` контекста нет: окно во время простоя не рвёт отрезок.
    public func applyTick(ts: Int64, state: TickState, contextID: Int64, idleSeconds: Int64) throws {
        let kind = state.spanKind
        let context: Int64? = state == .away ? nil : contextID
        var open = try store.openSpan()

        if let current = open, current.kind == kind, current.contextID == context, ts - current.end <= gap {
            try store.updateSpan(id: current.id, end: max(current.end, ts + step), isOpen: true)
            return
        }

        var start = ts
        // Порог простоя срабатывает позже реального ухода: простой начинается с последнего ввода.
        if state == .away, let current = open, current.kind == .active, ts - current.end <= gap {
            start = try rollBack(to: ts - idleSeconds, from: ts)
            open = try store.openSpan()
        }

        if let current = open {
            try close(current, at: start)
        } else if let last = try store.lastSpan(), last.end < start, start - last.end <= gap {
            // Прошлый отрезок закрыло событие (разблокировка, снятие паузы): встык к нему.
            start = last.end
        }
        try store.insertSpan(kind: kind, contextID: context, start: start, end: ts + step, isOpen: true)
    }

    /// Блокировка, сон или пауза: открыть отрезок с момента `t` или продлить уже открытый.
    public func hold(_ kind: SpanKind, at t: Int64) throws {
        precondition(kind.isHeld, "hold() only for locked, asleep, paused")
        if let current = try store.openSpan() {
            if current.kind == kind {
                try store.updateSpan(id: current.id, end: max(current.end, t), isOpen: true)
                return
            }
            try close(current, at: t)
        }
        try store.insertSpan(kind: kind, contextID: nil, start: t, end: t, isOpen: true)
    }

    /// Закончить отрезок `kind` в момент `t`, если открыт именно он.
    public func release(_ kind: SpanKind, at t: Int64) throws {
        guard let current = try store.openSpan(), current.kind == kind else { return }
        try store.updateSpan(id: current.id, end: max(current.end, t), isOpen: false)
    }

    /// Закрыть любой открытый отрезок, например когда пропали разрешения.
    public func closeOpen(at t: Int64) throws {
        if let current = try store.openSpan() {
            try close(current, at: t)
        }
    }

    /// Закрыть отрезок в момент `t`. Близкий `t` продлевает его до стыка, далёкий оставляет дыру.
    private func close(_ span: Span, at t: Int64) throws {
        let newEnd = (t < span.end || t - span.end <= gap) ? t : span.end
        if newEnd <= span.start {
            try store.deleteSpan(id: span.id)
        } else {
            try store.updateSpan(id: span.id, end: newEnd, isOpen: false)
        }
    }

    /// Откат простоя задним числом. Съедает только непрерывную цепочку `active`
    /// и останавливается на отрезке другого вида или на дыре. Возвращает начало простоя.
    private func rollBack(to target: Int64, from ts: Int64) throws -> Int64 {
        var boundary = ts
        for span in try store.spans(endingAfter: target) {
            if span.kind != .active || boundary - span.end > gap { break }
            if span.start < target {
                try store.updateSpan(id: span.id, end: target, isOpen: false)
                return target
            }
            try store.deleteSpan(id: span.id)
            boundary = span.start
        }
        return boundary
    }
}
