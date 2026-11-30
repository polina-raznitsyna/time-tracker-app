import ApplicationServices
import CollectorCore
import Foundation

/// Что удалось прочитать про окно в фокусе через Accessibility.
struct WindowInfo: Sendable {
    /// nil: заголовок прочитать не удалось (ошибка или таймаут), это не то же, что пустой заголовок.
    var title: String?
    /// Рамка окна в глобальных координатах экрана, начало сверху слева.
    var frame: CGRect?
    /// URL всех веб-областей окна: страница и, например, попап расширения.
    var webURLs: [String] = []
    /// Обход окна браузера уложился в бюджет. Для остальных приложений всегда true.
    var complete = true

    /// Адрес открытой страницы: первая веб-область с http(s).
    var pageURL: String? {
        webURLs.first { $0.hasPrefix("http://") || $0.hasPrefix("https://") }
    }
}

/// Чтение заголовка окна, рамки и веб-областей. Внутрь веб-областей не спускается:
/// там вся страница, тысячи узлов.
enum AXReader {
    private static let maxDepth = 14
    private static let maxNodes = 1000

    static func read(pid: pid_t, scanWebAreas: Bool, budget: TimeInterval = Constants.accessibilityBudget) -> WindowInfo {
        let deadline = Date().addingTimeInterval(budget)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Float(budget))

        guard let window = element(app, "AXFocusedWindow") else {
            return WindowInfo(title: nil, frame: nil, webURLs: [], complete: !scanWebAreas)
        }
        var info = WindowInfo()
        info.title = string(window, "AXTitle")
        info.frame = frame(of: window)
        guard scanWebAreas else { return info }

        var queue: [(element: AXUIElement, depth: Int)] = [(window, 0)]
        var visited = 0
        var index = 0
        while index < queue.count {
            if Date() > deadline || visited >= maxNodes {
                info.complete = false
                return info
            }
            let (node, depth) = queue[index]
            index += 1
            visited += 1

            if string(node, "AXRole") == "AXWebArea" {
                if let url = url(node, "AXURL") { info.webURLs.append(url) }
                continue
            }
            guard depth < maxDepth else { continue }
            for child in children(node) {
                queue.append((child, depth + 1))
            }
        }
        return info
    }

    // MARK: Атрибуты

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return error == .success ? value : nil
    }

    private static func element(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = value(parent, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    private static func url(_ element: AXUIElement, _ attribute: String) -> String? {
        guard let value = value(element, attribute) else { return nil }
        if let url = value as? URL { return url.absoluteString }
        return value as? String
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        guard let value = value(element, "AXChildren") else { return [] }
        return (value as? [AXUIElement]) ?? []
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        guard let positionValue = value(window, "AXPosition"), let sizeValue = value(window, "AXSize"),
              CFGetTypeID(positionValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: position, size: size)
    }
}
