import Foundation
import SQLite3

public struct DatabaseError: Error, CustomStringConvertible {
    public let code: Int32
    public let message: String
    public var description: String { "SQLite \(code): \(message)" }
}

public enum SQLValue: Equatable {
    case int(Int64)
    case text(String)
    case null

    public static func optional(_ value: Int64?) -> SQLValue {
        value.map { .int($0) } ?? .null
    }

    public static func bool(_ value: Bool) -> SQLValue { .int(value ? 1 : 0) }
}

public struct Row {
    let values: [SQLValue]

    public func int(_ index: Int) -> Int64 {
        if case let .int(value) = values[index] { return value }
        return 0
    }

    public func optionalInt(_ index: Int) -> Int64? {
        if case let .int(value) = values[index] { return value }
        return nil
    }

    public func text(_ index: Int) -> String {
        if case let .text(value) = values[index] { return value }
        return ""
    }
}

/// Тонкая обёртка над системным SQLite. Одно соединение, все вызовы с одного актора.
public final class Database {
    private let handle: OpaquePointer
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(path: String) throws {
        var pointer: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let code = sqlite3_open_v2(path, &pointer, flags, nil)
        guard code == SQLITE_OK, let pointer else {
            let message = pointer.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open database"
            sqlite3_close_v2(pointer)
            throw DatabaseError(code: code, message: message)
        }
        handle = pointer
    }

    deinit {
        sqlite3_close_v2(handle)
    }

    /// Один или несколько запросов без параметров. Строки результата игнорируются (PRAGMA их возвращает).
    public func execute(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(handle, sql, nil, nil, &error)
        if code != SQLITE_OK {
            let message = error.map { String(cString: $0) } ?? lastMessage
            sqlite3_free(error)
            throw DatabaseError(code: code, message: message)
        }
    }

    /// Запрос с параметрами, без результата.
    public func run(_ sql: String, _ params: [SQLValue] = []) throws {
        _ = try query(sql, params)
    }

    public func query(_ sql: String, _ params: [SQLValue] = []) throws -> [Row] {
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard prepared == SQLITE_OK, let statement else {
            throw DatabaseError(code: prepared, message: lastMessage)
        }
        defer { sqlite3_finalize(statement) }

        for (offset, value) in params.enumerated() {
            let index = Int32(offset + 1)
            let code: Int32
            switch value {
            case let .int(number): code = sqlite3_bind_int64(statement, index, number)
            case let .text(string): code = sqlite3_bind_text(statement, index, string, -1, Database.transient)
            case .null: code = sqlite3_bind_null(statement, index)
            }
            guard code == SQLITE_OK else { throw DatabaseError(code: code, message: lastMessage) }
        }

        var rows: [Row] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw DatabaseError(code: code, message: lastMessage) }
            let count = sqlite3_column_count(statement)
            var values: [SQLValue] = []
            values.reserveCapacity(Int(count))
            for column in 0..<count {
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER:
                    values.append(.int(sqlite3_column_int64(statement, column)))
                case SQLITE_NULL:
                    values.append(.null)
                default:
                    if let text = sqlite3_column_text(statement, column) {
                        values.append(.text(String(cString: text)))
                    } else {
                        values.append(.null)
                    }
                }
            }
            rows.append(Row(values: values))
        }
        return rows
    }

    public var lastInsertRowID: Int64 { sqlite3_last_insert_rowid(handle) }
    public var changes: Int { Int(sqlite3_changes(handle)) }

    /// Всё внутри одной транзакции: читатель снаружи видит либо всё, либо ничего.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private var lastMessage: String { String(cString: sqlite3_errmsg(handle)) }
}
