/// Определяет недоступность экрана по текущим сигналам, независимо от уведомлений.
public enum ScreenAvailability {
    public enum Reason: String, Sendable {
        case sessionLocked, offConsole, screenSaver, displayAsleep
    }

    public static func unavailableReason(
        frontBundleID: String?, sessionLocked: Bool, onConsole: Bool?, displayAsleep: Bool
    ) -> Reason? {
        if sessionLocked { return .sessionLocked }
        if onConsole == false { return .offConsole }
        // loginwindow сам по себе не подтверждает блокировку сеанса.
        if frontBundleID == "com.apple.ScreenSaver.Engine" { return .screenSaver }
        if displayAsleep { return .displayAsleep }
        return nil
    }

    /// Запасной выход из сна, если didWake потерялся или засыпание было отменено.
    /// Сам по себе тик во время DarkWake не доказывает доступность рабочего стола.
    public static func shouldRecoverSleep(sleepingSince: Int64?, now: Int64, screenAvailable: Bool) -> Bool {
        guard let since = sleepingSince else { return false }
        return now - since > Constants.gapTolerance && screenAvailable
    }

}
