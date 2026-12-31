// Verifies the placeholder greeting returned by AIDIOS.
import XCTest
import AIDIOS

final class AIDIOSTests: XCTestCase {
    func testGreetingReturnsExpectedPlaceholderGreeting() {
        XCTAssertEqual(AIDIOS.greeting, "Hello, world!")
    }
}
