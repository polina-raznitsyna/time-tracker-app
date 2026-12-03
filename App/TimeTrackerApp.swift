import AppKit
import CollectorCore
import SwiftUI

@main
struct TimeTrackerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    private var collector: Collector?
    private var events: SystemEvents?
    private var activity: NSObjectProtocol?
    private var loop: Task<Void, Never>?
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Вторая копия писала бы двойные кадры и тики.
        if let bundleID = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains(where: { $0 != NSRunningApplication.current }) {
            NSApp.terminate(nil)
            return
        }

        configureMenu()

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
            let collector = try Collector(store: store, frames: FrameStore()) { [weak self] status in
                Task { @MainActor [weak self] in
                    state.apply(status)
                    self?.updateIcon()
                }
            }
            self.collector = collector
            state.collector = collector
            events = SystemEvents(collector: collector)
            loop = Task { await collector.run() }
        } catch {
            state.showFatal("Не открылась база: \(error)")
        }
    }

    private func configureMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        item.button?.target = self
        item.button?.action = #selector(toggleMenu)
        item.button?.toolTip = "TimeTracker"
        popover.behavior = .transient
        let content = NSHostingController(rootView: MenuView(state: state))
        content.sizingOptions = [.preferredContentSize]
        popover.contentViewController = content
        state.onNewAbsence = { [weak self] in self?.showMenu(automatically: true) }
        updateIcon()
    }

    private func updateIcon() {
        let image = NSImage(systemSymbolName: state.iconName, accessibilityDescription: "TimeTracker")
        image?.isTemplate = true
        statusItem?.button?.image = image
    }

    @objc private func toggleMenu() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showMenu(automatically: false)
        }
    }

    private func showMenu(automatically: Bool) {
        guard !popover.isShown, let button = statusItem?.button else { return }
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        let window = popover.contentViewController?.view.window
        window?.makeKey()
        // Окно само ставит курсор в первое поле. Снимаем, а нужный фокус меню поставит само.
        window?.makeFirstResponder(nil)
        state.menuOpened(automatically: automatically)
    }
}
