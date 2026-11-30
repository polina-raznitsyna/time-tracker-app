import Foundation

/// Числа и имена, на которые опирается весь сборщик. Время везде в секундах UTC.
public enum Constants {
    /// Шаг тика.
    public static let tickInterval: Int64 = 10
    /// Без ввода дольше этого: уже не `active`.
    public static let idleThreshold: Int64 = 120
    /// Перерыв между тиками, который ещё не рвёт отрезок.
    public static let gapTolerance: Int64 = 30
    /// Отсутствие от этой длины даёт вопрос «что делала».
    public static let absenceQuestionThreshold: Int64 = 300
    /// Сколько ждать после конца дня UTC, прежде чем паковать его.
    public static let packDelayAfterDayEnd: Int64 = 120
    /// За сколько последних часов показывать неотвеченные отсутствия.
    public static let absenceLookback: Int64 = 24 * 3600

    /// Папка в Application Support. Не зависит от названия приложения.
    public static let dataFolderName = "TimeTracker"
    public static let databaseFileName = "collector.sqlite"
    public static let daysFolderName = "days"
    public static let dayVideoName = "day.mov"
    public static let dayVideoPartName = "day.part.mov"

    /// Размер полотна кадра и видео дня.
    public static let frameWidth = 1920
    public static let frameHeight = 1080
    public static let heicQuality = 0.7

    /// Общий бюджет на чтение Accessibility за тик.
    public static let accessibilityBudget: TimeInterval = 0.3

    public static let logSubsystem = "app.timetracker.mac"
}

/// Папки данных на диске.
public enum DataLocation {
    public static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(Constants.dataFolderName, isDirectory: true)
    }

    public static var database: URL { root.appendingPathComponent(Constants.databaseFileName) }
    public static var days: URL { root.appendingPathComponent(Constants.daysFolderName, isDirectory: true) }
}
