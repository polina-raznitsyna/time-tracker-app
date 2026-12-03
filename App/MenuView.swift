import AppKit
import CollectorCore
import SwiftUI

/// Окно строки меню: статус и пауза, куски отсутствия и пометка к ним, проблемы, настройки.
struct MenuView: View {
    @ObservedObject var state: AppState
    @State private var noteText = ""
    @FocusState private var noteFocused: Bool

    /// Подсветка строк отстоит от края окна на 5 pt, всё остальное на 16 pt.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(Grid.inset)
            separator
            VStack(alignment: .leading, spacing: 10) {
                if !state.status.absences.isEmpty {
                    absencesSection
                }
                noteField
            }
            .padding(Grid.inset)
            if !problems.isEmpty || needsPermissions {
                separator
                problemsSection
                    .padding(Grid.inset)
            }
            separator
            footer
                .padding(.top, 4)
        }
        .padding(Grid.edge)
        .frame(width: 320)
        .onChange(of: state.menuOpenCount) {
            noteFocused = state.menuOpenedAutomatically
        }
    }

    /// Одно семейство скруглений на всё окно: всё внутри капсулы. Подсветка строки тоже капсула
    /// и при этом повторяет угол окна, потому что отступ до края равен радиусу окна минус её радиус.
    enum Grid {
        /// Радиус угла окна NSPopover в macOS 26, замерен по снимку экрана.
        static let windowRadius: CGFloat = 20
        static let rowHeight: CGFloat = 30
        /// От края окна до подсветки строки: 20 − 30 / 2.
        static let edge: CGFloat = windowRadius - rowHeight / 2
        /// От подсветки строки до текста. Вместе с `edge` даёт 16 pt от края окна до любого текста.
        static let inset: CGFloat = 11
        /// Высота кнопок и кусков отсутствия.
        static let controlHeight: CGFloat = 26
    }

    private var separator: some View {
        Divider().padding(.horizontal, Grid.inset)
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
                .buttonStyle(CapsuleButtonStyle())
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
                Text("Пока тебя не было")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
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
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.accentColor))
                }
                .buttonStyle(.plain)
                .help("Отправить")
            }
        }
        // Поле-капсула 30 pt и круглая кнопка 22 pt в 4 pt от края: углы концентричны.
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(height: 30)
        .background(Capsule().fill(.quaternary))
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
            Button(button, action: action).buttonStyle(CapsuleButtonStyle())
        }
    }

    // MARK: Настройки

    private var footer: some View {
        VStack(spacing: 0) {
            // Строка с переключателем, как в системных меню, не подсвечивается: нажимается сам переключатель.
            HStack(spacing: 0) {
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
            .padding(.horizontal, Grid.inset)
            .frame(height: Grid.rowHeight)
            MenuRow(action: { NSApp.terminate(nil) }) {
                Text("Завершить TimeTracker")
                Spacer(minLength: 8)
                Text("⌘Q").foregroundStyle(.secondary)
            }
            .keyboardShortcut("q")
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
        return "\(prefix)\(time(absence.start))–\(time(absence.end))"
    }
}

/// Кнопка меню: капсула той же высоты, что и куски отсутствия.
private struct CapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(height: MenuView.Grid.controlHeight)
            .background(
                Capsule().fill(configuration.isPressed ? AnyShapeStyle(HierarchicalShapeStyle.tertiary) : AnyShapeStyle(HierarchicalShapeStyle.quaternary))
            )
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.5)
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
                .font(.system(size: 13).monospacedDigit())
                .padding(.horizontal, 11)
                .frame(height: MenuView.Grid.controlHeight)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(
                    Capsule()
                        .fill(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(HierarchicalShapeStyle.quaternary))
                )
                .contentShape(Capsule())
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
                .padding(.horizontal, MenuView.Grid.inset)
                .frame(height: MenuView.Grid.rowHeight)
                .contentShape(Capsule())
                .background(
                    Capsule()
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
