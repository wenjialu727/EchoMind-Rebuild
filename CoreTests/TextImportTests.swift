import XCTest
#if SWIFT_PACKAGE
@testable import EchoCore
#else
@testable import EchoMind
#endif

final class TextImportTests: XCTestCase {
    func testImportBounds() {
        for body in [""," \r\n ","测试123！","🤝"] {
            XCTAssertNotNil(TextInput(title:"A",body:body).issue)
        }
        let full = "A" + String(repeating:"👩‍💻",count:49999)
        XCTAssertNil(TextInput(title:"",body:full).issue)
        let over = TextInput(title:"",body:full+"\r\n")
        XCTAssertEqual(over.count,50001)
        XCTAssertNotNil(over.issue)
        XCTAssertEqual(over.body.last,"\n")
        XCTAssertNotNil(TextInput(title:String(repeating:"字",count:101),body:"A").issue)
    }

    func testGeneratedTitle() {
        let first = String(repeating:"e\u{301}",count:24)
        let body = " \r\n  " + first + "abc  \rLast"
        let input = TextInput(title:"  ",body:body)
        XCTAssertEqual(input.name,first)
        XCTAssertEqual(input.body," \n  " + first + "abc  \nLast")
        XCTAssertEqual(TextInput(title:" Manual ",body:body).name,"Manual")
        XCTAssertEqual(TextInput(title:"",body:"中文 don't re-enter he’s 10 / ABC").words,4)
    }

    func testTextMatch() {
        let input = TextInput(title:"",body:" A\r\n B ")
        XCTAssertTrue(input.matches("A\n B"))
        for other in ["a\n B","A B","A\nB","A\n  B"] { XCTAssertFalse(input.matches(other)) }
        XCTAssertFalse(TextInput(title:"",body:"café").matches("cafe\u{301}"))
    }

    func testPasteSelection() {
        let text = "😀 bank river"
        XCTAssertEqual(TextInput.inserting("shore\r\n", in:text, at:NSRange(location:3,length:4)), "😀 shore\n river")
        XCTAssertNil(TextInput.inserting("x", in:text, at:NSRange(location:1,length:0)))
        for cluster in ["👨‍👩‍👧‍👦","e\u{301}","🇨🇳","👩🏽‍💻"] {
            for split in 1..<cluster.utf16.count {
                XCTAssertNil(TextInput.inserting("x", in:cluster, at:NSRange(location:split,length:0)))
                XCTAssertNil(TextInput.inserting("x", in:cluster, at:NSRange(location:0,length:split)))
            }
            XCTAssertEqual(TextInput.inserting("x",in:cluster,at:NSRange(location:cluster.utf16.count,length:0)),cluster+"x")
        }
        XCTAssertNil(TextInput.inserting("", in:text, at:nil))
        XCTAssertEqual(TextInput.inserting("!", in:text, at:nil),text+"!")
    }
}
