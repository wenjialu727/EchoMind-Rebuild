import XCTest
#if SWIFT_PACKAGE
@testable import EchoCore
#else
@testable import EchoMind
#endif

final class MaterialRulesTests: XCTestCase {
    func testMaterialAnchorUniqueness() {
        let original = "We sat. The bank was closed."
        let anchor = 12
        XCTAssertEqual(MaterialRules.relocate(original,anchor:anchor,to:"😀. The bank was closed."),8)
        for bad in ["A. The bank was closed. The bank was closed.","X The bank was closed.",
                    "The BANK was closed.","The bank was closed!"] {
            XCTAssertNil(MaterialRules.relocate(original,anchor:anchor,to:bad))
        }
        XCTAssertNil(MaterialRules.relocate("😀bank.",anchor:1,to:"😀bank."))
    }

    func testScanTransformRoundTrip() throws {
        let region = PhotoRegion(x:0.125,y:0.25,w:0.5,h:0.75,turns:3)
        let encoded = try region.encoded()
        XCTAssertEqual(try PhotoRegion.decode(encoded),region)
        XCTAssertEqual(try PhotoRegion.decode(nil),PhotoRegion())
        XCTAssertThrowsError(try PhotoRegion.decode("{}"))
        XCTAssertThrowsError(try PhotoRegion(x:0.5,w:0.6).encoded())
        XCTAssertThrowsError(try PhotoRegion(turns:4).encoded())
        XCTAssertThrowsError(try PhotoRegion(h:0).encoded())
        XCTAssertThrowsError(try PhotoRegion(version:2).encoded())
    }

    func testScanIdentityRejectsStaleResults() {
        let token = PhotoScanToken(draft:"D",revision:2,asset:"A",region:PhotoRegion())
        XCTAssertTrue(token.matches(token,draft:"D",revision:2,asset:"A",region:PhotoRegion()))
        XCTAssertFalse(token.matches(nil,draft:"D",revision:2,asset:"A",region:PhotoRegion()))
        XCTAssertFalse(token.matches(token,draft:"D",revision:3,asset:"A",region:PhotoRegion()))
        XCTAssertFalse(token.matches(token,draft:"D",revision:2,asset:"B",region:PhotoRegion()))
        XCTAssertFalse(token.matches(token,draft:"D",revision:2,asset:"A",region:PhotoRegion(turns:3)))
        let retry = PhotoScanToken(draft:"D",revision:2,asset:"A",region:PhotoRegion())
        XCTAssertFalse(token.matches(retry,draft:"D",revision:2,asset:"A",region:PhotoRegion()))
    }
}
