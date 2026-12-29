import XCTest
#if SWIFT_PACKAGE
@testable import EchoCore
#else
@testable import EchoMind
#endif

final class HomeRulesTests: XCTestCase {
    func testLibraryFilterAndImportRoute() {
        var route = LibraryRoute()
        route.select("listening")
        let saved = route.top
        route.showImported(kind:"listening")
        XCTAssertEqual(route.filter,"listening")
        XCTAssertEqual(route.top,saved)
        route.showImported(kind:"reading")
        XCTAssertEqual(route.filter,"all")
        XCTAssertNotEqual(route.top,saved)
        let again = route.top
        route.all()
        XCTAssertNotEqual(route.top,again)
        route.select("reading")
        route.all()
        XCTAssertEqual(route.filter,"all")
    }

    func testRecentResumeByIdentity() {
        let old = ["one","two","three"]
        XCTAssertEqual(RecentSelection.resolve("two",previous:old,current:["two","one","three"]),"two")
        XCTAssertEqual(RecentSelection.resolve("two",previous:old,current:["one","three"]),"three")
        XCTAssertEqual(RecentSelection.resolve("three",previous:old,current:["two"]),"two")
        XCTAssertEqual(RecentSelection.resolve(nil,previous:[],current:old),"one")
        XCTAssertNil(RecentSelection.resolve("one",previous:old,current:[]))
    }

    func testReliableProgressOnly() {
        XCTAssertNil(HomePosition.reading("Short text.",anchor:0))
        XCTAssertNil(HomePosition.reading("😀 abc",anchor:1))
        XCTAssertNil(HomePosition.reading("abc",anchor:4))
        XCTAssertEqual(HomePosition.reading("😀 a b c",anchor:5),50)
        XCTAssertNil(HomePosition.playback(0,duration:nil))
        XCTAssertNil(HomePosition.playback(0,duration:0))
        XCTAssertNil(HomePosition.playback(19000,duration:18000))
        XCTAssertEqual(HomePosition.playback(6100,duration:18000)?.title,"00:06 / 00:18")
        XCTAssertEqual(HomePosition.playback(0,duration:18000)?.fraction,0)
    }
}
