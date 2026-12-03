import ApplicationServices
import CollectorCore
import CoreGraphics
import Foundation
import os

/// Что показывает меню. Сборщик отдаёт снимок после каждого тика и события.
struct CollectorStatus: Equatable, Sendable {
    enum Mode: Equatable, Sendable {
        case starting
        case recording
        case paused(since: Int64)
        case locked
        case asleep
        case needsAccessibility
    }

    var mode: Mode = .starting
    var lastTickAt: Int64?
    var lastFrame: FrameKind?
    /// Тиков подряд без кадра из-за ошибки захвата или записи.
    var failedFramesInRow = 0
    var accessibility = false
    var screenRecording = false
    var userIsActive = false
    var absences: [Absence] = []
    /// Дни, которые не упаковались, с причиной.
    var packFailures: [String: String] = [:]
    var databaseError: String?

    var isPaused: Bool {
        if case .paused = mode { return true }
        return false
    }
}

/// Сердце сборщика: цикл тика раз в 10 секунд, режимы (пауза, сон, блокировка) и запись в базу.
/// Единственный владелец соединения с базой.
actor Collector {
    enum SystemEvent: Sendable {
        case willSleep, didWake, screenLocked, screenUnlocked
    }

    private let store: Store
    private let engine: SpanEngine
    private let frames: FrameStore
    private let packer: DayPacker
    private let publish: @Sendable (CollectorStatus) -> Void
    private let log = Logger(subsystem: Constants.logSubsystem, category: "collector")

    private var status = CollectorStatus()
    private var paused = false
    private var sleepingSince: Int64?
    private var lastTickTS: Int64
    private var lastContext: (bundleID: String, title: String, url: URLNormalizer.Result)?
    private var lastPackCheck: Int64 = 0
    private lazy var placeholder: Data? = FrameImage.black().flatMap { FrameImage.encodeHEIC($0) }

    init(store: Store, frames: FrameStore, publish: @escaping @Sendable (CollectorStatus) -> Void) throws {
        self.store = store
        self.engine = SpanEngine(store: store)
        self.frames = frames
        self.packer = DayPacker(frames: frames)
        self.publish = publish
        // Прошлый запуск мог упасть: у открытого отрезка `end_ts` уже последний подтверждённый момент.
        try store.closeOpenSpans()
        self.lastTickTS = try store.lastTickTS() ?? 0
    }

    // MARK: Цикл

    /// Тик на каждой границе 10 секунд по часам. Цикл сам выравнивается после сна и задержек.
    func run() async {
        startPacking(now: Self.now())
        while !Task.isCancelled {
            let now = Date().timeIntervalSince1970
            let step = Double(Constants.tickInterval)
            let next = (now / step).rounded(.down) * step + step
            try? await Task.sleep(nanoseconds: UInt64(max(0.001, next - now) * 1_000_000_000))
            await tick()
        }
    }

    private func tick() async {
        let front = await MainActor.run { FrontApp.current() }
        let date = Date()
        let now = Int64(date.timeIntervalSince1970)
        status.accessibility = Permissions.accessibility
        status.screenRecording = Permissions.screenRecording
        status.userIsActive = false
        defer {
            refreshAbsences(now: now)
            if now - lastPackCheck >= 3600 { startPacking(now: now) }
            publishStatus()
        }

        let screenUnavailable = SessionProbe.screenUnavailable(front: front)
        // При служебном пробуждении тики могут выполняться, пока рабочий стол недоступен.
        // Без didWake выходим из сна только после подтверждения доступности экрана.
        if ScreenAvailability.shouldRecoverSleep(sleepingSince: sleepingSince, now: now, screenAvailable: !screenUnavailable) {
            wake(at: now)
        }
        if let held = heldMode(screenUnavailable: screenUnavailable) {
            write { try engine.hold(held, at: now) }
            status.mode = modeFor(held, at: now)
            return
        }
        // Без Accessibility не видно попап Proton Pass, поэтому не снимаем вообще.
        guard status.accessibility else {
            write { try engine.closeOpen(at: now) }
            status.mode = .needsAccessibility
            return
        }
        status.mode = .recording

        let ts = now - now % Constants.tickInterval
        guard ts > lastTickTS else { return }

        let app = front ?? FrontApp(pid: 0, bundleID: "unknown", name: "")
        let isBrowser = KnownApps.browsers.contains(app.bundleID)
        let window = app.pid > 0 ? AXReader.read(pid: app.pid, scanWebAreas: isBrowser) : WindowInfo()
        let idle = Int64(IdleProbe.seconds())
        let media = MediaProbe.isPlaying()
        let mic = MicProbe.inUse()
        let offset = TimeZoneProbe.utcOffset(at: date)
        let state = TickState.classify(idleSeconds: idle, mediaPlaying: media, micInUse: mic)
        status.userIsActive = state == .active

        // Заголовок не прочитался (таймаут), а приложение то же: берём прошлый, чтобы не рвать отрезок.
        var title = window.title.map(TitleNormalizer.normalize) ?? ""
        var url = window.pageURL.map(URLNormalizer.normalize) ?? URLNormalizer.normalize("")
        if window.title == nil, let last = lastContext, last.bundleID == app.bundleID {
            title = last.title
            url = last.url
        }

        var frame = frameDecision(window: window, isBrowser: isBrowser)
        var image: CGImage?
        if frame == .saved {
            if status.screenRecording {
                do {
                    image = try await ScreenCapturer.capture(focusedWindowFrame: window.frame, excludingBundleIDs: KnownApps.hiddenFromCapture)
                } catch {
                    log.error("capture failed: \(String(describing: error), privacy: .public)")
                    frame = .failed
                }
            } else {
                frame = .failed
            }
            // Пока ждали кадр, могли включить паузу или заблокировать экран: такой кадр не пишем.
            if paused || sleepingSince != nil || SessionProbe.screenUnavailable(front: front) { return }
        }

        frame = writeFrame(frame, image: image, ts: ts)
        let tick = { (contextID: Int64) in
            Tick(ts: ts, utcOffset: offset, contextID: contextID, idleSeconds: idle, state: state, mediaPlaying: media, micInUse: mic, frame: frame)
        }
        write {
            let appID = try store.appID(bundleID: app.bundleID, name: app.name)
            let contextID = try store.contextID(appID: appID, title: title, url: url.url, domain: url.domain)
            guard try store.insertTick(tick(contextID)) else { return }
            try engine.applyTick(ts: ts, state: state, contextID: contextID, idleSeconds: idle)
        }

        lastTickTS = ts
        lastContext = (app.bundleID, title, url)
        status.lastTickAt = ts
        status.lastFrame = frame
        status.failedFramesInRow = frame == .failed ? status.failedFramesInRow + 1 : 0
    }

    private func frameDecision(window: WindowInfo, isBrowser: Bool) -> FrameKind {
        if window.webURLs.contains(where: KnownApps.isExtensionPage) { return .blocked }
        if isBrowser, !window.complete { return .unchecked }
        return .saved
    }

    /// Пишет кадр или заглушку. Возвращает итоговый вид кадра: при ошибке записи `failed`.
    private func writeFrame(_ frame: FrameKind, image: CGImage?, ts: Int64) -> FrameKind {
        let data: Data?
        switch frame {
        case .saved: data = image.flatMap { FrameImage.encodeHEIC($0) }
        case .blocked, .unchecked: data = placeholder
        case .failed: return .failed
        }
        guard let data else { return .failed }
        do {
            try frames.writeFrame(data, ts: ts)
            return frame
        } catch {
            log.error("frame write failed: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }

    // MARK: Режимы

    /// Режим по приоритету: пауза, сон, экран недоступен. nil: обычная работа.
    private func heldMode(screenUnavailable: Bool) -> SpanKind? {
        if paused { return .paused }
        if sleepingSince != nil { return .asleep }
        if screenUnavailable { return .locked }
        return nil
    }

    private func modeFor(_ kind: SpanKind, at t: Int64) -> CollectorStatus.Mode {
        switch kind {
        case .paused:
            if case let .paused(since) = status.mode { return .paused(since: since) }
            return .paused(since: t)
        case .asleep: return .asleep
        default: return .locked
        }
    }

    func handle(_ event: SystemEvent, at t: Int64) async {
        log.notice("system event \(String(describing: event), privacy: .public) at \(t)")
        switch event {
        case .willSleep:
            sleepingSince = t
            if !paused {
                write { try engine.hold(.asleep, at: t) }
                status.mode = .asleep
            }
        case .didWake:
            if sleepingSince != nil { wake(at: t) }
            let front = await MainActor.run { FrontApp.current() }
            if !paused, sleepingSince == nil, SessionProbe.screenUnavailable(front: front) {
                write { try engine.hold(.locked, at: t) }
                status.mode = .locked
            }
            startPacking(now: t)
        case .screenLocked:
            // Уведомление может запоздать или не означать блокировку текущего сеанса.
            // Подтверждаем его свежим опросом; если состояние ещё не обновилось, поймаем на тике.
            let front = await MainActor.run { FrontApp.current() }
            if !paused, sleepingSince == nil, SessionProbe.screenUnavailable(front: front) {
                write { try engine.hold(.locked, at: t) }
                status.mode = .locked
            }
        case .screenUnlocked:
            let front = await MainActor.run { FrontApp.current() }
            if !SessionProbe.screenUnavailable(front: front) {
                write { try engine.release(.locked, at: t) }
            }
        }
        publishStatus()
    }

    private func wake(at t: Int64) {
        sleepingSince = nil
        write { try engine.release(.asleep, at: t) }
    }

    // MARK: Команды из меню

    /// Пауза без срока: ничего не пишется, пока её не снимут. После перезапуска сборщик снова пишет.
    func setPaused(_ on: Bool) {
        guard on != paused else { return }
        let now = Self.now()
        paused = on
        if on {
            write { try engine.hold(.paused, at: now) }
            status.mode = .paused(since: now)
        } else {
            write { try engine.release(.paused, at: now) }
            status.mode = .recording
        }
        publishStatus()
    }

    /// Один ответ «что делала» на несколько отсутствий: каждое получает свою заметку с тем же текстом.
    /// Пустой текст значит «пропустить».
    func answer(_ absences: [Absence], text: String) {
        let now = Self.now()
        write {
            for absence in absences {
                try store.insertNote(kind: .awayAnswer, start: absence.start, end: absence.end, text: text, createdAt: now)
            }
        }
        refreshAbsences(now: now)
        publishStatus()
    }

    func addQuickNote(_ text: String) {
        let now = Self.now()
        write { try store.insertNote(kind: .quick, start: now, end: nil, text: text, createdAt: now) }
    }

    // MARK: Служебное

    private func refreshAbsences(now: Int64) {
        let since = now - Constants.absenceLookback
        do {
            status.absences = Absences.pending(spans: try store.spans(since: since), answers: try store.absenceAnswers(since: since))
        } catch {
            log.error("absences failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func startPacking(now: Int64) {
        lastPackCheck = now
        let packer = self.packer
        Task {
            let report = await packer.packPending(now: now)
            await self.finishPacking(report)
        }
    }

    private func finishPacking(_ report: DayPacker.Report) {
        guard !report.skipped else { return }
        status.packFailures = report.failedDays
        publishStatus()
    }

    /// Одна транзакция. Ошибка базы не роняет сборщик, а видна в меню.
    private func write(_ body: () throws -> Void) {
        do {
            try store.transaction(body)
            status.databaseError = nil
        } catch {
            log.error("database: \(String(describing: error), privacy: .public)")
            status.databaseError = String(describing: error)
        }
    }

    private func publishStatus() {
        publish(status)
    }

    private static func now() -> Int64 {
        Int64(Date().timeIntervalSince1970)
    }
}
