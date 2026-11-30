import AppKit
import CollectorCore
import SwiftUI

@main
struct TimeTrackerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuView(state: delegate.state)
        } label: {
            MenuBarIcon(state: delegate.state)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    private var collector: Collector?
    private var events: SystemEvents?
    private var activity: NSObjectProtocol?
    private var loop: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Вторая копия писала бы двойные кадры и тики.
        if let bundleID = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains(where: { $0 != NSRunningApplication.current }) {
            NSApp.terminate(nil)
            return
        }

        // Без этого macOS включает App Nap и растягивает тики. Сну Mac не мешает.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Сбор кадров и сигналов раз в 10 секунд"
        )
        LoginItem.enableOnFirstLaunch()
        Permissions.requestMissing()

        do {
            let store = try Store.open()
            let state = self.state
            let collector = try Collector(store: store, frames: FrameStore()) { status in
                Task { @MainActor in state.apply(status) }
            }
            self.collector = collector
            state.collector = collector
            events = SystemEvents(collector: collector)
            loop = Task { await collector.run() }
        } catch {
            state.showFatal("Не открылась база: \(error)")
        }
    }
}
