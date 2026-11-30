import Foundation

/// Схема базы `collector.sqlite`. Версия хранится в `PRAGMA user_version`.
enum Schema {
    static let version: Int64 = 1

    static let pragmas = """
    PRAGMA journal_mode = WAL;
    PRAGMA synchronous = NORMAL;
    PRAGMA foreign_keys = ON;
    PRAGMA busy_timeout = 2000;
    """

    static let v1 = """
    CREATE TABLE apps (
      id        INTEGER PRIMARY KEY,
      bundle_id TEXT NOT NULL UNIQUE,
      name      TEXT NOT NULL
    );

    CREATE TABLE contexts (
      id           INTEGER PRIMARY KEY,
      app_id       INTEGER NOT NULL REFERENCES apps(id),
      window_title TEXT NOT NULL DEFAULT '',
      url          TEXT NOT NULL DEFAULT '',
      domain       TEXT NOT NULL DEFAULT '',
      UNIQUE (app_id, window_title, url)
    );

    CREATE TABLE ticks (
      ts            INTEGER PRIMARY KEY,
      utc_offset    INTEGER NOT NULL,
      context_id    INTEGER NOT NULL REFERENCES contexts(id),
      idle_s        INTEGER NOT NULL,
      state         TEXT NOT NULL CHECK (state IN ('active','passive','away')),
      media_playing INTEGER NOT NULL CHECK (media_playing IN (0,1)),
      mic_in_use    INTEGER NOT NULL CHECK (mic_in_use IN (0,1)),
      frame         TEXT NOT NULL CHECK (frame IN ('saved','blocked','unchecked','failed'))
    );

    CREATE TABLE spans (
      id         INTEGER PRIMARY KEY,
      kind       TEXT NOT NULL CHECK (kind IN ('active','passive','away','locked','asleep','paused')),
      context_id INTEGER REFERENCES contexts(id),
      start_ts   INTEGER NOT NULL,
      end_ts     INTEGER NOT NULL,
      is_open    INTEGER NOT NULL DEFAULT 0 CHECK (is_open IN (0,1)),
      CHECK (end_ts >= start_ts)
    );
    CREATE INDEX spans_start ON spans(start_ts);
    CREATE INDEX spans_end ON spans(end_ts);
    CREATE UNIQUE INDEX spans_one_open ON spans(is_open) WHERE is_open = 1;

    CREATE TABLE notes (
      id         INTEGER PRIMARY KEY,
      kind       TEXT NOT NULL CHECK (kind IN ('away_answer','quick')),
      start_ts   INTEGER NOT NULL,
      end_ts     INTEGER,
      text       TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      source     TEXT NOT NULL DEFAULT 'menubar'
    );
    CREATE INDEX notes_start ON notes(start_ts);
    """

    /// Настраивает соединение и создаёт таблицы в пустой базе.
    static func prepare(_ db: Database) throws {
        try db.execute(pragmas)
        let current = try db.query("PRAGMA user_version").first?.int(0) ?? 0
        if current == 0 {
            try db.transaction {
                try db.execute(v1)
                try db.execute("PRAGMA user_version = \(version)")
            }
        } else if current > version {
            throw DatabaseError(code: 0, message: "database schema \(current) is newer than app schema \(version)")
        }
    }
}
