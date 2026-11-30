import Foundation

/// Чистит заголовок окна от того, что меняется само и рвало бы отрезок на каждом тике.
public enum TitleNormalizer {
    /// Значки-крутилки, которые агенты в терминале ставят в начало заголовка.
    private static let spinnerScalars: Set<Unicode.Scalar> = Set("✳✶✻✽✢✦✧·*⏺●○◐◓◑◒◴◷◶◵".unicodeScalars)
    private static let leadingCounter = try! NSRegularExpression(pattern: #"^[\(\[]\d+[\)\]]\s*"#)
    private static let trailingCounter = try! NSRegularExpression(pattern: #"\s*[\(\[]\d+[\)\]]$"#)

    public static func normalize(_ title: String) -> String {
        let scalars = title.unicodeScalars
        var index = scalars.startIndex
        while index < scalars.endIndex, isSpinner(scalars[index]) || scalars[index].properties.isWhitespace {
            index = scalars.index(after: index)
        }
        var result = String(title[index...])
        result = replace(leadingCounter, in: result)
        result = replace(trailingCounter, in: result)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isSpinner(_ scalar: Unicode.Scalar) -> Bool {
        // Шрифт Брайля: из него собраны крутилки вроде ⠋⠙⠹.
        (0x2800...0x28FF).contains(scalar.value) || spinnerScalars.contains(scalar)
    }

    private static func replace(_ regex: NSRegularExpression, in text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }
}

/// Приводит URL к виду для хранения: схема, хост и путь. Хвост после `?` и `#` отбрасывается,
/// в нём часто лежат одноразовые коды и подписи.
public enum URLNormalizer {
    public struct Result: Equatable {
        public var url: String
        public var domain: String
    }

    public static func normalize(_ raw: String) -> Result {
        guard let components = URLComponents(string: raw), let scheme = components.scheme else {
            return Result(url: "", domain: "")
        }
        let host = components.host ?? ""
        var url = scheme + "://" + host
        if let port = components.port { url += ":\(port)" }
        url += components.percentEncodedPath
        var domain = host.lowercased()
        if domain.hasPrefix("www.") { domain.removeFirst(4) }
        return Result(url: url, domain: domain)
    }
}
