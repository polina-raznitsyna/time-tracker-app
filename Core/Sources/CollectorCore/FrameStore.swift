import Foundation

/// Папки дней с кадрами. Место кадра вычисляется из времени тика, в базе не хранится:
///
///     days/<ГГГГ-ММ-ДД UTC>/<ЧЧ-ММ-СС UTC>.heic   пока день не упакован
///     days/<ГГГГ-ММ-ДД UTC>/day.mov               после упаковки, отметка = секунды от полуночи UTC
public struct FrameStore: Sendable {
    public let root: URL

    public init(root: URL = DataLocation.days) {
        self.root = root
    }

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    public static func dayName(_ ts: Int64) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(ts)))
        return String(format: "%04ld-%02ld-%02ld", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    public static func secondsFromMidnight(_ ts: Int64) -> Int64 {
        let remainder = ts % 86_400
        return remainder >= 0 ? remainder : remainder + 86_400
    }

    public static func dayStart(_ ts: Int64) -> Int64 {
        ts - secondsFromMidnight(ts)
    }

    public static func frameName(_ ts: Int64) -> String {
        let seconds = secondsFromMidnight(ts)
        return String(format: "%02ld-%02ld-%02ld.heic", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
    }

    /// Обратно из имени кадра: `11-13-40.heic` → 40420.
    public static func secondsFromMidnight(frameName name: String) -> Int64? {
        guard name.hasSuffix(".heic") else { return nil }
        let parts = name.dropLast(5).split(separator: "-")
        guard parts.count == 3, let h = Int64(parts[0]), let m = Int64(parts[1]), let s = Int64(parts[2]),
              (0..<24).contains(h), (0..<60).contains(m), (0..<60).contains(s) else { return nil }
        return h * 3600 + m * 60 + s
    }

    public func dayFolder(_ ts: Int64) -> URL {
        root.appendingPathComponent(FrameStore.dayName(ts), isDirectory: true)
    }

    public func frameURL(_ ts: Int64) -> URL {
        dayFolder(ts).appendingPathComponent(FrameStore.frameName(ts))
    }

    /// Пишет кадр через временное имя: упаковщик никогда не видит недописанный файл.
    public func writeFrame(_ data: Data, ts: Int64) throws {
        let folder = dayFolder(ts)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let final = frameURL(ts)
        let temporary = final.appendingPathExtension("tmp")
        try data.write(to: temporary)
        if rename(temporary.path, final.path) != 0 {
            let code = errno
            try? FileManager.default.removeItem(at: temporary)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
    }

    /// Папки прошедших дней, после конца которых прошло больше `packDelayAfterDayEnd`, от старых к новым.
    public func daysReadyToPack(now: Int64) -> [URL] {
        let todayStart = FrameStore.dayStart(now)
        // Прошлый день ещё рано трогать, если полночь была только что.
        let cutoff = now - todayStart > Constants.packDelayAfterDayEnd ? todayStart : todayStart - 86_400
        let lastReadyDay = FrameStore.dayName(cutoff - 1)
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders
            .filter { isDayName($0.lastPathComponent) && $0.lastPathComponent <= lastReadyDay }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func isDayName(_ name: String) -> Bool {
        let parts = name.split(separator: "-")
        return name.count == 10 && parts.count == 3 && parts.allSatisfy { Int($0) != nil }
    }
}
