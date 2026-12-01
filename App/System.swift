import AppKit
import ApplicationServices
import CollectorCore
import CoreGraphics
import ServiceManagement

/// Приложения, которые сборщик узнаёт по bundle ID.
enum KnownApps {
    /// Браузеры: у них читаем URL страницы и ищем страницы расширений.
    static let browsers: Set<String> = [
        "app.zen-browser.zen",
        "org.mozilla.firefox",
        "com.apple.Safari",
        "com.google.Chrome",
        "company.thebrowser.Browser",
        "com.brave.Browser",
        "com.microsoft.edgemac",
    ]

    /// Окна этих приложений исключены из захвата независимо от фокуса; остальной экран снимается.
    static let hiddenFromCapture: Set<String> = [
        "me.proton.pass.electron",
    ]

    /// Страницы расширений: попап Proton Pass и его настройки. Вместо кадра заглушка.
    static let extensionSchemes = ["moz-extension://", "chrome-extension://", "safari-web-extension://"]

    static func isExtensionPage(_ url: String) -> Bool {
        extensionSchemes.contains { url.hasPrefix($0) }
    }
}

enum Permissions {
    static var accessibility: Bool { AXIsProcessTrusted() }
    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }

    /// Системные запросы при запуске, если разрешений ещё нет.
    static func requestMissing() {
        if !accessibility {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        if !screenRecording {
            _ = CGRequestScreenCaptureAccess()
        }
    }

    static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    static func openScreenRecordingSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    private static func open(_ link: String) {
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }
}

enum LoginItem {
    private static let configuredKey = "loginItemConfigured"

    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    /// Автозапуск включается сам один раз, при первом запуске. Дальше решает переключатель в меню.
    static func enableOnFirstLaunch() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: configuredKey) else { return }
        defaults.set(true, forKey: configuredKey)
        try? set(true)
    }
}

/// Переводит уведомления системы в события сборщика. Время берётся прямо в обработчике:
/// обработчик сна нередко доходит до сборщика уже после пробуждения.
final class SystemEvents {
    private var tokens: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    init(collector: Collector) {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        let subscriptions: [(NotificationCenter, Notification.Name, Collector.SystemEvent)] = [
            (workspace, NSWorkspace.willSleepNotification, .willSleep),
            (workspace, NSWorkspace.didWakeNotification, .didWake),
            (workspace, NSWorkspace.screensDidSleepNotification, .screenLocked),
            (workspace, NSWorkspace.screensDidWakeNotification, .screenUnlocked),
            (workspace, NSWorkspace.sessionDidResignActiveNotification, .screenLocked),
            (workspace, NSWorkspace.sessionDidBecomeActiveNotification, .screenUnlocked),
            (distributed, Notification.Name("com.apple.screenIsLocked"), .screenLocked),
            (distributed, Notification.Name("com.apple.screenIsUnlocked"), .screenUnlocked),
            (distributed, Notification.Name("com.apple.screensaver.didstart"), .screenLocked),
            (distributed, Notification.Name("com.apple.screensaver.didstop"), .screenUnlocked),
        ]
        tokens = subscriptions.map { subscription in
            let (center, name, event) = subscription
            let token = center.addObserver(forName: name, object: nil, queue: nil) { _ in
                let time = Int64(Date().timeIntervalSince1970)
                Task { await collector.handle(event, at: time) }
            }
            return (center, token)
        }
    }

    deinit {
        for (center, token) in tokens {
            center.removeObserver(token)
        }
    }
}
