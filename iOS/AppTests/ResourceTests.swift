import XCTest
@testable import EchoMind

final class ResourceTests: XCTestCase {
    func testBundleResourcesAndCore() throws {
        let sample = try XCTUnwrap(ReadingSample.load())
        XCTAssertEqual(sample.lines.count, 2)
        XCTAssertEqual(sample.targets, ["bank", "bank"])
        XCTAssertEqual(sample.lines.first, "We sat on the bank of the river.")
        XCTAssertEqual(sample.lines.last, "Later, I went to the bank to deposit cash.")
        for name in LicenseFile.allCases {
            XCTAssertFalse(try XCTUnwrap(name.content).isEmpty)
        }
        XCTAssertNotNil(try Fixture.load()["W16"])
        XCTAssertNil(Bundle.main.url(forResource: "ENV06-cases", withExtension: "csv"))
    }

    func testTabOrderAndReviewProjection() {
        XCTAssertEqual(SectionID.allCases.map(\.title), ["今天", "材料", "生词", "复习"])
        XCTAssertTrue(ReviewState(day: StudyDay(Date(), zone: .current)).queue.isEmpty)
    }
}
