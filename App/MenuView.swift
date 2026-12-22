import AppKit
import SwiftUI

/// Окно строки меню: статус и пауза, быстрая пометка, проблемы, настройки.
struct MenuView: View {
    @ObservedObject var state: AppState
    @State private var noteText = ""
    @FocusState private var noteFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Grid.sectionGap) {
            header
            separator
            noteField
            if !problems.isEmpty || needsPermissions {
                separator
                problemsSection
            }
            separator
            footer
        }
        .padding(Grid.edge)
        .frame(width: Grid.width)
    }

    enum Grid {
        static let width: CGFloat = 320
        /// Поле окна, одинаковое со всех четырёх сторон.
        static let edge: CGFloat = 10
        /// Между секциями и разделителями.
        static let sectionGap: CGFloat = 10
        /// Между элементами одной группы.
        static let gap: CGFloat = 8
        /// Между строками настроек.
        static let rowGap: CGFloat = 4
        /// Отступ коробки контрола со всех сторон.
        static let inset: CGFloat = 6
        /// Боковое поле текста: в коробке текст стоит в `inset + textInset` от её края.
        static let textInset: CGFloat = 2
        static let radius: CGFloat = 10
        /// Высота строки основного текста и заголовка.
        static let textLine: CGFloat = 16
        static let titleLine: CGFloat = 18
        /// Высота коробки контрола получается из отступа и строки текста.
        static let controlHeight: CGFloat = textLine + 2 * inset
        /// Зазор фигуры, вложенной в контрол: кнопка отправки в поле. Её радиус меньше на этот зазор.
        static let nestedInset: CGFloat = 4
        static let nestedSize: CGFloat = controlHeight - 2 * nestedInset
        static let nestedRadius: CGFloat = radius - nestedInset

        static let textFont = Font.system(size: 13)
        static let subtitleFont = Font.system(size: 11)
        static let titleFont = Font.system(size: 14, weight: .semibold)
        static let iconFont = Font.system(size: 11, weight: .semibold)

        static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
        static var nestedShape: RoundedRectangle { RoundedRectangle(cornerRadius: nestedRadius, style: .continuous) }
    }

    private var separator: some View {
        Rectangle()
            .fill(.primary.opacity(0.1))
            .frame(height: 1)
            .padding(.horizontal, Grid.textInset)
    }

    // MARK: Статус

    /// Кнопка и текст выровнены по верху: оба начинаются от поля окна.
    private var header: some View {
        HStack(alignment: .top, spacing: Grid.gap) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Grid.titleFont)
                    .frame(minHeight: Grid.titleLine)
                Text(subtitle)
                    .font(Grid.subtitleFont.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 14)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 2)
            .padding(.horizontal, 2 * Grid.textInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(state.status.isPaused ? "Продолжить" : "Пауза") { state.togglePause() }
                .buttonStyle(MenuButtonStyle())
                .fixedSize()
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

    // MARK: Быстрая пометка

    private var showsSubmit: Bool { noteFocused || !trimmedNote.isEmpty }

    private var noteField: some View {
        HStack(spacing: Grid.inset) {
            TextField("Быстрая пометка", text: $noteText, prompt: Text("Быстрая пометка").foregroundStyle(.secondary))
                .textFieldStyle(.plain)
                .font(Grid.textFont)
                .padding(.horizontal, Grid.textInset)
                .focused($noteFocused)
                .focusEffectDisabled()
                .onSubmit(submit)
            if showsSubmit {
                Button(action: submit) {
                    Image(systemName: "arrow.up")
                        .font(Grid.iconFont)
                        .foregroundStyle(.white)
                        .frame(width: Grid.nestedSize, height: Grid.nestedSize)
                        .background(Grid.nestedShape.fill(Color.accentColor))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Сохранить пометку")
                .help("Сохранить пометку")
            }
        }
        .padding(.leading, Grid.inset)
        .padding(.trailing, showsSubmit ? Grid.nestedInset : Grid.inset)
        .frame(height: Grid.controlHeight)
        .background(Grid.shape.fill(.quaternary))
    }

    private var trimmedNote: String {
        noteText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func submit() {
        guard !trimmedNote.isEmpty else { return }
        state.submitNote(trimmedNote)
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
        VStack(alignment: .leading, spacing: Grid.gap) {
            ForEach(problems, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(Grid.textFont)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Grid.textInset)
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
        HStack(spacing: Grid.gap) {
            Text(text)
                .font(Grid.textFont)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Grid.textInset)
            Spacer(minLength: 0)
            Button(button, action: action).buttonStyle(MenuButtonStyle())
        }
    }

    // MARK: Настройки

    /// Обе строки собраны одним `MenuRow`. Строка с переключателем, как в системных меню,
    /// не подсвечивается: нажимается сам переключатель.
    private var footer: some View {
        VStack(spacing: Grid.rowGap) {
            MenuRow(content: {
                Text("Запускать при входе").textLine()
            }, accessory: {
                Toggle("", isOn: Binding(
                    get: { state.loginItemEnabled },
                    set: { state.setLoginItem($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            })
            MenuRow(action: { NSApp.terminate(nil) }, content: {
                Text("Завершить TimeTracker").textLine()
            }, accessory: {
                Text("⌘Q")
                    .textLine()
                    .foregroundStyle(.secondary)
            })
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
}

private extension View {
    /// Одна строка текста: высота строки из системы и боковое поле, которое есть у любого текста окна.
    func textLine() -> some View {
        self.font(MenuView.Grid.textFont)
            .lineLimit(1)
            .frame(height: MenuView.Grid.textLine)
            .padding(.horizontal, MenuView.Grid.textInset)
    }

    /// Коробка контрола: один отступ со всех сторон и общая фигура с заливкой.
    func controlBox(_ fill: some ShapeStyle) -> some View {
        padding(MenuView.Grid.inset)
            .background(MenuView.Grid.shape.fill(fill))
            .contentShape(MenuView.Grid.shape)
    }
}

/// Кнопка меню: та же коробка, что поле и строки настроек.
private struct MenuButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textLine()
            .controlBox(configuration.isPressed ? HierarchicalShapeStyle.tertiary : HierarchicalShapeStyle.quaternary)
            .opacity(isEnabled ? 1 : 0.5)
    }
}

/// Строка настроек: та же коробка контрола, только без заливки. Текст слева, справа переключатель
/// или шорткат, оба внутри коробки с её отступом. С `action` строка нажимается и подсвечивается
/// при наведении, без него это просто строка. Размеры в обоих случаях одни.
private struct MenuRow<Content: View, Accessory: View>: View {
    var action: (() -> Void)? = nil
    @ViewBuilder let content: Content
    @ViewBuilder let accessory: Accessory
    @State private var hovering = false

    var body: some View {
        if let action = action {
            Button(action: action) {
                row.background(
                    MenuView.Grid.shape
                        .fill(hovering ? AnyShapeStyle(HierarchicalShapeStyle.quaternary) : AnyShapeStyle(Color.clear))
                )
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: MenuView.Grid.gap) {
            content
            Spacer(minLength: 0)
            accessory
        }
        .padding(.horizontal, MenuView.Grid.inset)
        .frame(height: MenuView.Grid.controlHeight)
        .contentShape(MenuView.Grid.shape)
    }
}
