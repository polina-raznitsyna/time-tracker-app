import Foundation

/// Все SQL-запросы сборщика. Логики отрезков здесь нет, она в `SpanEngine`.
public final class Store {
    public let db: Database

    public init(db: Database) throws {
        self.db = db
        try Schema.prepare(db)
    }

    /// Открывает базу в папке данных, создаёт папку при необходимости.
    public static func open(at url: URL = DataLocation.database) throws -> Store {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return try Store(db: Database(path: url.path))
    }

    public static func inMemory() throws -> Store {
        try Store(db: Database(path: ":memory:"))
    }

    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try db.transaction(body)
    }

    // MARK: Справочники

    public func appID(bundleID: String, name: String) throws -> Int64 {
        try db.run("INSERT OR IGNORE INTO apps (bundle_id, name) VALUES (?, ?)", [.text(bundleID), .text(name)])
        guard let row = try db.query("SELECT id, name FROM apps WHERE bundle_id = ?", [.text(bundleID)]).first else {
            throw DatabaseError(code: 0, message: "app row missing after insert")
        }
        if row.text(1) != name, !name.isEmpty {
            try db.run("UPDATE apps SET name = ? WHERE id = ?", [.text(name), .int(row.int(0))])
        }
        return row.int(0)
    }

    /// Пустые заголовок и URL хранятся пустой строкой: так работает уникальность.
    public func contextID(appID: Int64, title: String, url: String, domain: String) throws -> Int64 {
        try db.run(
            "INSERT OR IGNORE INTO contexts (app_id, window_title, url, domain) VALUES (?, ?, ?, ?)",
            [.int(appID), .text(title), .text(url), .text(domain)]
        )
        guard let row = try db.query(
            "SELECT id FROM contexts WHERE app_id = ? AND window_title = ? AND url = ?",
            [.int(appID), .text(title), .text(url)]
        ).first else {
            throw DatabaseError(code: 0, message: "context row missing after insert")
        }
        return row.int(0)
    }

    // MARK: Тики

    /// Возвращает false, если тик с таким временем уже есть.
    @discardableResult
    public func insertTick(_ tick: Tick) throws -> Bool {
        try db.run(
            """
            INSERT OR IGNORE INTO ticks (ts, utc_offset, context_id, idle_s, state, media_playing, mic_in_use, frame)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .int(tick.ts), .int(tick.utcOffset), .int(tick.contextID), .int(tick.idleSeconds),
                .text(tick.state.rawValue), .bool(tick.mediaPlaying), .bool(tick.micInUse), .text(tick.frame.rawValue),
            ]
        )
        return db.changes == 1
    }

    public func lastTickTS() throws -> Int64? {
        try db.query("SELECT MAX(ts) FROM ticks").first?.optionalInt(0)
    }

    // MARK: Отрезки

    private static let spanColumns = "id, kind, context_id, start_ts, end_ts, is_open"

    private func spans(_ sql: String, _ params: [SQLValue] = []) throws -> [Span] {
        try db.query(sql, params).compactMap { row in
            guard let kind = SpanKind(rawValue: row.text(1)) else { return nil }
            return Span(id: row.int(0), kind: kind, contextID: row.optionalInt(2), start: row.int(3), end: row.int(4), isOpen: row.int(5) == 1)
        }
    }

    public func openSpan() throws -> Span? {
        try spans("SELECT \(Store.spanColumns) FROM spans WHERE is_open = 1").first
    }

    /// Отрезок, закончившийся последним.
    public func lastSpan() throws -> Span? {
        try spans("SELECT \(Store.spanColumns) FROM spans ORDER BY end_ts DESC, id DESC LIMIT 1").first
    }

    /// Отрезки, которые кончаются позже `ts`, от новых к старым.
    public func spans(endingAfter ts: Int64) throws -> [Span] {
        try spans("SELECT \(Store.spanColumns) FROM spans WHERE end_ts > ? ORDER BY start_ts DESC, id DESC", [.int(ts)])
    }

    /// Отрезки, которые кончаются позже `ts`, по порядку.
    public func spans(since ts: Int64) throws -> [Span] {
        try spans("SELECT \(Store.spanColumns) FROM spans WHERE end_ts > ? ORDER BY start_ts, id", [.int(ts)])
    }

    @discardableResult
    public func insertSpan(kind: SpanKind, contextID: Int64?, start: Int64, end: Int64, isOpen: Bool) throws -> Int64 {
        try db.run(
            "INSERT INTO spans (kind, context_id, start_ts, end_ts, is_open) VALUES (?, ?, ?, ?, ?)",
            [.text(kind.rawValue), .optional(contextID), .int(start), .int(end), .bool(isOpen)]
        )
        return db.lastInsertRowID
    }

    public func updateSpan(id: Int64, end: Int64, isOpen: Bool) throws {
        try db.run("UPDATE spans SET end_ts = ?, is_open = ? WHERE id = ?", [.int(end), .bool(isOpen), .int(id)])
    }

    public func deleteSpan(id: Int64) throws {
        try db.run("DELETE FROM spans WHERE id = ?", [.int(id)])
    }

    /// При запуске: `end_ts` открытого отрезка уже последний подтверждённый момент, остаётся снять флаг.
    public func closeOpenSpans() throws {
        try db.run("UPDATE spans SET is_open = 0 WHERE is_open = 1")
    }

    // MARK: Заметки

    public func insertNote(kind: NoteKind, start: Int64, end: Int64?, text: String, createdAt: Int64) throws {
        try db.run(
            "INSERT INTO notes (kind, start_ts, end_ts, text, created_at) VALUES (?, ?, ?, ?, ?)",
            [.text(kind.rawValue), .int(start), .optional(end), .text(text), .int(createdAt)]
        )
    }

    /// Ответы про отсутствия, которые кончаются позже `ts`.
    public func absenceAnswers(since ts: Int64) throws -> [Note] {
        try db.query(
            "SELECT id, start_ts, end_ts, text, created_at FROM notes WHERE kind = 'away_answer' AND COALESCE(end_ts, start_ts) > ? ORDER BY start_ts",
            [.int(ts)]
        ).map { row in
            Note(id: row.int(0), kind: .awayAnswer, start: row.int(1), end: row.optionalInt(2), text: row.text(3), createdAt: row.int(4))
        }
    }
}
