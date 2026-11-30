import AppKit
import CollectorCore
import SwiftUI

/// Окно строки меню: статус и пауза, вопрос после отсутствия, быстрая пометка, проблемы, настройки.
struct MenuView: View {
    @ObservedObject var state: AppState
    @State private var answerText = ""
    @State private var noteText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let absence = state.status.absences.first {
                Divider()
                question(absence, remaining: state.status.absences.count - 1)
            }
            Divider()
            TextField("Быстрая пометка", text: $noteText)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    state.addQuickNote(noteText)
                    noteText = ""
                }
            if !problems.isEmpty || needsPermissions {
                Divider()
                problemsSection
            }
            Divider()
            footer
        }
        .padding(12)
        .frame(width: 320)
    }

    // MARK: Статус

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button(state.status.isPaused ? "Продолжить" : "Пауза") { state.togglePause() }
                .disabled(state.status.mode == .starting)
        }
    }

    private var title: String {
        switch state.status.mode {
        case .starting: return "Запуск"
        case .recording: return "Идёт запись"
        case let .paused(since): return "На паузе с \(Self.time(since))"
        case .locked: return "Экран заблокирован"
        case .asleep: return "Mac спит"
        case .needsAccessibility: return "Нужен Универсальный доступ"
        }
    }

    private var subtitle: String {
        guard let last = state.status.lastTickAt else { return "Записей ещё нет" }
        switch state.status.lastFrame {
        case .blocked, .unchecked: return "Последний тик в \(Self.time(last, seconds: true)), вместо кадра заглушка"
        case .failed: return "Последний тик в \(Self.time(last, seconds: true)), кадр не снялся"
        default: return "Последний кадр в \(Self.time(last, seconds: true))"
        }
    }

    // MARK: Вопрос

    private func question(_ absence: Absence, remaining: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Что делала \(Self.interval(absence))?")
                .font(.subheadline)
            TextField("Ответ", text: $answerText)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    let text = answerText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    state.answer(absence, text: text)
                    answerText = ""
                }
            HStack {
                Button("Пропустить") {
                    state.answer(absence, text: "")
                    answerText = ""
                }
                .buttonStyle(.link)
                Spacer()
                if remaining > 0 {
                    Text("Ещё \(remaining)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Проблемы

    private var needsPermissions: Bool {
        !state.status.accessibility || !state.status.screenRecording
    }

    private var problems: [String] {
        var list: [String] = []
        if let error = state.startupError { list.append(error) }
        if let error = state.status.databaseError { list.append("Ошибка базы: \(error)") }
        if state.status.failedFramesInRow >= 3 { list.append("Кадры не снимаются уже \(state.status.failedFramesInRow) тиков подряд") }
        if !state.status.packFailures.isEmpty {
            list.append("Не упакованы дни: \(state.status.packFailures.keys.sorted().joined(separator: ", "))")
        }
        return list
    }

    private var problemsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(problems, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.caption)
            }
            if !state.status.accessibility {
                permissionRow("Нет Универсального доступа, сбор остановлен", button: "Открыть") {
                    Permissions.openAccessibilitySettings()
                }
            }
            if !state.status.screenRecording {
                permissionRow("Нет доступа к записи экрана", button: "Открыть") {
                    Permissions.openScreenRecordingSettings()
                }
                permissionRow("Уже выдала доступ?", button: "Перезапустить") {
                    state.relaunch()
                }
            }
        }
    }

    private func permissionRow(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(text).font(.caption)
            Spacer(minLength: 8)
            Button(button, action: action).controlSize(.small)
        }
    }

    // MARK: Настройки

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Запускать при входе", isOn: Binding(
                get: { state.loginItemEnabled },
                set: { state.setLoginItem($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            Button("Выйти") { NSApp.terminate(nil) }
                .buttonStyle(.link)
        }
    }

    // MARK: Время

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let timeWithSecondsFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    /// Время на часах сейчас: пояс берётся текущий.
    static func time(_ ts: Int64, seconds: Bool = false) -> String {
        let formatter = seconds ? timeWithSecondsFormatter : timeFormatter
        formatter.timeZone = .current
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
    }

    static func interval(_ absence: Absence) -> String {
        let start = Date(timeIntervalSince1970: TimeInterval(absence.start))
        let prefix = Calendar.current.isDateInToday(start) ? "" : "вчера "
        return "\(prefix)с \(time(absence.start)) до \(time(absence.end))"
    }
}

struct MenuBarIcon: View {
    @ObservedObject var state: AppState

    var body: some View {
        Image(systemName: state.iconName)
    }
}
