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
    var onNewAbsence: (() -> Void)?
    private var presentedAbsenceStarts: Set<Int64>?

    func apply(_ newStatus: CollectorStatus) {
        if newStatus != status { status = newStatus }

        let pendingStarts = Set(newStatus.absences.map(\.start))
        // При запуске старые вопросы остаются в меню, но сами его не открывают.
        guard let presented = presentedAbsenceStarts else {
            presentedAbsenceStarts = pendingStarts
            return
        }
        guard newStatus.mode == .recording, newStatus.userIsActive else { return }
        let newStarts = pendingStarts.subtracting(presented)
        guard !newStarts.isEmpty else { return }
        presentedAbsenceStarts = presented.union(newStarts)
        onNewAbsence?()
    }

    func showFatal(_ message: String) {
        startupError = message
    }

    /// Иконка в строке меню по приоритету: проблема, пауза, вопрос, заглушка, запись.
    var iconName: String {
        if hasProblem { return "exclamationmark.triangle" }
        if status.isPaused { return "pause.circle.fill" }
        if !status.absences.isEmpty { return "questionmark.circle" }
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

    func answer(_ absence: Absence, text: String) {
        Task { await collector?.answer(absence, text: text) }
    }

    func addQuickNote(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task { await collector?.addQuickNote(trimmed) }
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
