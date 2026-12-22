import AppKit
import CollectorCore
import Foundation

/// Состояние меню на главном потоке. Систему само не читает: получает снимки от сборщика
/// и передаёт ему команды.
@MainActor
final class AppState: ObservableObject {
    @Published private(set) var status = CollectorStatus()
    @Published private(set) var loginItemEnabled = LoginItem.isEnabled
    @Published private(set) var startupError: String?

    var collector: Collector?

    func apply(_ newStatus: CollectorStatus) {
        if newStatus != status { status = newStatus }
    }

    func showFatal(_ message: String) {
        startupError = message
    }

    /// Иконка в строке меню показывает только запись, по приоритету: проблема, пауза, заглушка, запись.
    var iconName: String {
        if hasProblem { return "exclamationmark.triangle" }
        if status.isPaused { return "pause.circle.fill" }
        if status.lastFrame == .blocked || status.lastFrame == .unchecked { return "lock.circle" }
        return "dot.circle"
    }

    var hasProblem: Bool {
        startupError != nil
            || status.mode == .needsAccessibility
            || (!status.screenRecording && status.mode == .recording)
            || status.failedFramesInRow >= 3
            || !status.packFailures.isEmpty
            || status.databaseError != nil
    }

    func togglePause() {
        let pause = !status.isPaused
        Task { await collector?.setPaused(pause) }
    }

    func submitNote(_ text: String) {
        Task { await collector?.addQuickNote(text) }
    }

    func setLoginItem(_ enabled: Bool) {
        try? LoginItem.set(enabled)
        loginItemEnabled = LoginItem.isEnabled
    }

    /// Запись экрана начинает работать только после перезапуска приложения.
    func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }
}
