import Foundation

/// Разметка тика по сигналам ввода, видео и микрофона.
public enum TickState: String, Sendable {
    case active, passive, away

    public var spanKind: SpanKind {
        switch self {
        case .active: return .active
        case .passive: return .passive
        case .away: return .away
        }
    }

    /// Ввод был недавно: `active`. Иначе видео или микрофон: `passive`. Иначе `away`.
    public static func classify(idleSeconds: Int64, mediaPlaying: Bool, micInUse: Bool) -> TickState {
        if idleSeconds < Constants.idleThreshold { return .active }
        if mediaPlaying || micInUse { return .passive }
        return .away
    }
}

public enum SpanKind: String, Sendable {
    case active, passive, away, locked, asleep, paused

    /// Отрезки, которые ведут системные события и пауза, а не тики.
    public var isHeld: Bool { self == .locked || self == .asleep || self == .paused }
}

/// Что стало с кадром тика.
public enum FrameKind: String, Sendable {
    /// Кадр снят и записан.
    case saved
    /// Заглушка: впереди Proton Pass или открыт его попап.
    case blocked
    /// Заглушка: не успели проверить окно браузера на попап.
    case unchecked
    /// Кадра нет: захват или запись упали.
    case failed
}

public enum NoteKind: String, Sendable {
    case awayAnswer = "away_answer"
    case quick
}

public struct Span: Equatable, Sendable {
    public var id: Int64
    public var kind: SpanKind
    public var contextID: Int64?
    public var start: Int64
    public var end: Int64
    public var isOpen: Bool

    public init(id: Int64, kind: SpanKind, contextID: Int64?, start: Int64, end: Int64, isOpen: Bool) {
        self.id = id
        self.kind = kind
        self.contextID = contextID
        self.start = start
        self.end = end
        self.isOpen = isOpen
    }
}

public struct Note: Equatable, Sendable {
    public var id: Int64
    public var kind: NoteKind
    public var start: Int64
    public var end: Int64?
    public var text: String
    public var createdAt: Int64

    public init(id: Int64, kind: NoteKind, start: Int64, end: Int64?, text: String, createdAt: Int64) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.text = text
        self.createdAt = createdAt
    }
}

/// Непрерывное отсутствие: подряд идущие `away`, `locked`, `asleep`.
public struct Absence: Equatable, Hashable, Sendable {
    public var start: Int64
    public var end: Int64

    public init(start: Int64, end: Int64) {
        self.start = start
        self.end = end
    }
}

public struct Tick: Equatable, Sendable {
    public var ts: Int64
    public var utcOffset: Int64
    public var contextID: Int64
    public var idleSeconds: Int64
    public var state: TickState
    public var mediaPlaying: Bool
    public var micInUse: Bool
    public var frame: FrameKind

    public init(ts: Int64, utcOffset: Int64, contextID: Int64, idleSeconds: Int64, state: TickState, mediaPlaying: Bool, micInUse: Bool, frame: FrameKind) {
        self.ts = ts
        self.utcOffset = utcOffset
        self.contextID = contextID
        self.idleSeconds = idleSeconds
        self.state = state
        self.mediaPlaying = mediaPlaying
        self.micInUse = micInUse
        self.frame = frame
    }
}
