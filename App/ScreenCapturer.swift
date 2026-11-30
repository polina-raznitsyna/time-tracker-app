import CollectorCore
import CoreGraphics
import Foundation
import ScreenCaptureKit

enum CaptureError: Error {
    case noDisplay
    case canvas
}

/// Разовый снимок экрана, на котором окно в фокусе. Результат всегда полотно 1920×1080
/// с чёрными полями, чтобы кадры разных экранов одинаково ложились в видео дня.
enum ScreenCapturer {
    static func capture(focusedWindowFrame: CGRect?, excludingBundleIDs excluded: Set<String>) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let targetID = displayID(for: focusedWindowFrame) ?? CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == targetID }) ?? content.displays.first else {
            throw CaptureError.noDisplay
        }
        let hiddenApps = content.applications.filter { excluded.contains($0.bundleIdentifier) }
        let filter = SCContentFilter(display: display, excludingApplications: hiddenApps, exceptingWindows: [])

        // Снимаем сразу в нужном масштабе с пропорциями экрана, поля дорисовываем сами.
        let bounds = CGDisplayBounds(display.displayID)
        let scale = min(Double(Constants.frameWidth) / bounds.width, Double(Constants.frameHeight) / bounds.height)
        let configuration = SCStreamConfiguration()
        configuration.width = max(2, Int((bounds.width * scale).rounded()))
        configuration.height = max(2, Int((bounds.height * scale).rounded()))
        configuration.showsCursor = true

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        guard let framed = FrameImage.letterboxed(image) else { throw CaptureError.canvas }
        return framed
    }

    /// Экран под центром окна в фокусе. Координаты Accessibility и дисплеев общие, начало сверху слева.
    private static func displayID(for frame: CGRect?) -> CGDirectDisplayID? {
        guard let frame else { return nil }
        var display: CGDirectDisplayID = 0
        var count: UInt32 = 0
        let center = CGPoint(x: frame.midX, y: frame.midY)
        guard CGGetDisplaysWithPoint(center, 1, &display, &count) == .success, count > 0 else { return nil }
        return display
    }
}
