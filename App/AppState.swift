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
    /// Отсутствия, выбранные в меню: к ним привяжется следующая пометка.
    @Published var selectedAbsences: Set<Absence> = []
    /// Растёт при каждом открытии меню. По нему меню ставит или снимает фокус с поля.
    @Published private(set) var menuOpenCount = 0
    private(set) var menuOpenedAutomatically = false

    var collector: Collector?
    var onNewAbsence: (() -> Void)?
    private var presentedAbsenceStarts: Set<Int64>?

    func apply(_ newStatus: CollectorStatus) {
        if newStatus != status { status = newStatus }
        let pending = Set(newStatus.absences)
        if !selectedAbsences.isSubset(of: pending) { selectedAbsences.formIntersection(pending) }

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

    /// Сам открыл меню после возвращения: выбран последний кусок отсутствия, курсор в поле.
    /// Открыла сама: ничего не выбрано, курсора в поле нет.
    func menuOpened(automatically: Bool) {
        menuOpenedAutomatically = automatically
        selectedAbsences = automatically ? Set(status.absences.suffix(1)) : []
        menuOpenCount += 1
    }

    /// Иконка в строке меню показывает только запись, по приоритету: проблема, пауза, заглушка, запись.
    /// О неотвеченных отсутствиях напоминает само меню, открываясь после возвращения.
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

    /// Пометка из поля: с выбранными кусками это ответ про них, без выбора обычная пометка на сейчас.
    func submitNote(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if selectedAbsences.isEmpty {
            Task { await collector?.addQuickNote(trimmed) }
        } else {
            answer(text: trimmed)
        }
    }

    func skipSelected() {
        answer(text: "")
    }

    private func answer(text: String) {
        let absences = status.absences.filter { selectedAbsences.contains($0) }
        selectedAbsences = []
        Task { await collector?.answer(absences, text: text) }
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
