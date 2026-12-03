import AppKit
import CollectorCore
import SwiftUI

/// Окно строки меню: статус и пауза, куски отсутствия и пометка к ним, проблемы, настройки.
struct MenuView: View {
    @ObservedObject var state: AppState
    @State private var noteText = ""
    @FocusState private var noteFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            if !state.status.absences.isEmpty {
                absencesSection
            }
            noteField
            if !problems.isEmpty || needsPermissions {
                Divider()
                problemsSection
            }
            Divider()
            footer
        }
        .padding(12)
        .frame(width: 320)
        .onChange(of: state.menuOpenCount) {
            noteFocused = state.menuOpenedAutomatically
        }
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

    // MARK: Отсутствия и пометка

    private var absencesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Пока тебя не было").font(.subheadline)
                Spacer(minLength: 8)
                // Ссылка держит место и без выбора, чтобы строка не прыгала.
                Button("Пропустить") { state.skipSelected() }
                    .buttonStyle(.link)
                    .opacity(state.selectedAbsences.isEmpty ? 0 : 1)
                    .disabled(state.selectedAbsences.isEmpty)
            }
            FlowLayout(spacing: 6) {
                ForEach(state.status.absences, id: \.self) { absence in
                    AbsenceChip(
                        title: Self.interval(absence),
                        isSelected: state.selectedAbsences.contains(absence)
                    ) {
                        if state.selectedAbsences.contains(absence) {
                            state.selectedAbsences.remove(absence)
                        } else {
                            state.selectedAbsences.insert(absence)
                        }
                    }
                }
            }
        }
    }

    private var noteField: some View {
        HStack(spacing: 4) {
            TextField(state.selectedAbsences.isEmpty ? "Быстрая пометка" : "Что делала в это время", text: $noteText)
                .textFieldStyle(.plain)
                .focused($noteFocused)
                .focusEffectDisabled()
                .onSubmit(submit)
            if !trimmedNote.isEmpty {
                Button(action: submit) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .help("Отправить")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary))
    }

    private var trimmedNote: String {
        noteText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func submit() {
        guard !trimmedNote.isEmpty else { return }
        state.submitNote(noteText)
        noteText = ""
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
        VStack(spacing: 2) {
            MenuRow(action: { state.setLoginItem(!state.loginItemEnabled) }) {
                Text("Запускать при входе")
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(
                    get: { state.loginItemEnabled },
                    set: { state.setLoginItem($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            }
            MenuRow(action: { NSApp.terminate(nil) }) {
                Text("Завершить TimeTracker")
                Spacer(minLength: 8)
                Text("⌘Q").foregroundStyle(.secondary)
            }
            .keyboardShortcut("q")
        }
        // Подсветка строк шире контента на 6 pt с каждой стороны, текст остаётся на одной линии с остальным меню.
        .padding(.horizontal, -6)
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
        return "\(prefix)\(time(absence.start))–\(time(absence.end))"
    }
}

/// Кусок отсутствия, который выбирается и снимается нажатием.
private struct AbsenceChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.callout.monospacedDigit())
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(HierarchicalShapeStyle.quaternary))
                )
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }
}

/// Строка во всю ширину меню с подсветкой при наведении, как в системных меню строки меню.
private struct MenuRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) { content }
                .padding(.horizontal, 6)
                .frame(height: 24)
                .contentShape(Rectangle())
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(hovering ? AnyShapeStyle(HierarchicalShapeStyle.quaternary) : AnyShapeStyle(Color.clear))
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Раскладывает элементы в строки и переносит, когда не помещаются по ширине.
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row {
        var indices: [Int] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !row.indices.isEmpty, row.width + spacing + size.width > width {
                rows.append(row)
                row = Row(y: row.y + row.height + spacing)
            }
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}
