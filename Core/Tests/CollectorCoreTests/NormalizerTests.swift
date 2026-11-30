import XCTest
@testable import CollectorCore

final class NormalizerTests: XCTestCase {
    func testTitleCountersAndSpinnersAreStripped() {
        XCTAssertEqual(TitleNormalizer.normalize("(3) Telegram"), "Telegram")
        XCTAssertEqual(TitleNormalizer.normalize("Inbox (12)"), "Inbox")
        XCTAssertEqual(TitleNormalizer.normalize("⠋ claude: fix tests"), "claude: fix tests")
        XCTAssertEqual(TitleNormalizer.normalize("✳ Фигуры"), "Фигуры")
        XCTAssertEqual(TitleNormalizer.normalize("No project / Проверки для сборщика"), "No project / Проверки для сборщика")
    }

    func testURLKeepsSchemeHostPathOnly() {
        let result = URLNormalizer.normalize("https://www.Example.com/login/callback?code=SECRET#token=X")
        XCTAssertEqual(result.url, "https://www.Example.com/login/callback")
        XCTAssertEqual(result.domain, "example.com")
        XCTAssertEqual(URLNormalizer.normalize("https://user:pass@site.dev:8443/a").url, "https://site.dev:8443/a")
        XCTAssertEqual(URLNormalizer.normalize("t3code://app/").url, "t3code://app/")
        XCTAssertEqual(URLNormalizer.normalize("not a url"), URLNormalizer.Result(url: "", domain: ""))
    }
}
