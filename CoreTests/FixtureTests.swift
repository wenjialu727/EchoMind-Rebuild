import XCTest
#if SWIFT_PACKAGE
@testable import EchoCore
#else
@testable import EchoMind
#endif

struct Fixture {
    let input: String
    let expected: String

    enum Invalid: Error { case table }

    static func parse(_ csv: String) throws -> [String: Fixture] {
        // Frozen ENV06 uses unquoted fields. Reject format drift rather than skipping cases.
        var lines = csv.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if lines.last == "" { lines.removeLast() }
        guard lines.first == "id,layer,owner,cr,scenario,input,expected" else { throw Invalid.table }
        var records: [String: Fixture] = [:]
        let limits = ["W": 16, "M": 4, "D": 2, "L": 1]
        for line in lines.dropFirst() {
            let f = line.components(separatedBy: ",")
            guard f.count == 7, f.allSatisfy({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
                  let maxID = limits[f[1]], let n = Int(f[0].suffix(2)), (1...maxID).contains(n),
                  f[0] == f[1] + String(format: "%02d", n), records[f[0]] == nil,
                  f[2].range(of: #"^S[0-9]{2}$"#, options: .regularExpression) != nil,
                  f[3].range(of: #"^CR(0[1-9]|[12][0-9]|3[0-3])$"#, options: .regularExpression) != nil
            else { throw Invalid.table }
            records[f[0]] = Fixture(input: f[5].replacingOccurrences(of: "\\n", with: "\n"), expected: f[6])
        }
        guard records.count == limits.values.reduce(0, +) else { throw Invalid.table }
        return records
    }

    static var catalogURL: URL {
        #if SWIFT_PACKAGE
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/ENV06-cases.csv")
        #else
        Bundle(for: FixtureTests.self).bundleURL.appendingPathComponent("ENV06-cases.csv")
        #endif
    }

    static func load(from url: URL = catalogURL) throws -> [String: Fixture] {
        return try parse(String(contentsOf: url, encoding: .utf8))
    }
}

func fixture(_ id: String) throws -> Fixture {
    try XCTUnwrap(Fixture.load()[id])
}

final class FixtureTests: XCTestCase {
    func testFrozenCatalog() throws {
        let cases = try Fixture.load()
        XCTAssertEqual(cases.count, 23)
        XCTAssertEqual(cases["W01"]?.input, "😀 bank bank.\n😀 bank bank.")
        XCTAssertEqual(cases["W16"]?.expected, "静默丢弃|不写入")
    }

    func testMissingAndDuplicateCatalog() throws {
        XCTAssertThrowsError(try Fixture.load(from: Fixture.catalogURL.appendingPathExtension("missing")))
        let csv = try String(contentsOf: Fixture.catalogURL, encoding: .utf8)
        XCTAssertThrowsError(try Fixture.parse(csv.replacingOccurrences(of: "W02,W,", with: "W01,W,")))
        XCTAssertThrowsError(try Fixture.parse(csv.replacingOccurrences(of: "拒绝范围|不猜其他位置", with: "")))
    }

    func testRejectMalformedCatalog() {
        let header = "id,layer,owner,cr,scenario,input,expected\n"
        let row = "W01,W,S12,CR10,range,bank,ok\n"
        for bad in ["", header, header + row + row, header + row + "W02,W,S12,CR10,a,b,"] {
            XCTAssertThrowsError(try Fixture.parse(bad))
        }
    }
}
