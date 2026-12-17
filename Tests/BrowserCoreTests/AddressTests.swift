import XCTest
@testable import BrowserCore

final class AddressTests: XCTestCase {
    func testAddress() {
        XCTAssertEqual(Address.resolve("example.com")?.absoluteString, "https://example.com")
        XCTAssertEqual(Address.resolve("http://127.0.0.1:8000")?.port, 8000)
        XCTAssertEqual(Address.resolve("localhost:8100/")?.scheme, "http")
        XCTAssertNotNil(Address.resolve("пример.рф"))
        XCTAssertNil(Address.resolve("http://name:password@localhost"))
        XCTAssertNil(Address.resolve("file:///Volumes/foo"))
        XCTAssertNil(Address.resolve("javascript:alert(1)"))
        XCTAssertNil(Address.resolve("data:text/html,hi"))
        XCTAssertNil(Address.resolve("   "))
    }

    func testSearchQuery() {
        let query = "c++ shaders & стекло #mac"
        for provider in SearchProvider.allCases {
            let url = Address.resolve(query, provider: provider)!
            XCTAssertTrue(url.absoluteString.contains("c%2B%2B"))
            XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, query)
        }
    }
}
