import XCTest
#if SWIFT_PACKAGE
@testable import EchoCore
#else
@testable import EchoMind
#endif

final class ProbeTests: XCTestCase {
    func testCropAndRetry() {
        XCTAssertEqual(PageCrop(x: -0.1,y: 0.22,w: 0.55,h: 1).pixels(101,101),
                       CGRect(x: 0,y: 22,width: 46,height: 79))
        XCTAssertNil(PageCrop(x: .nan,y: 0,w: 1,h: 1).pixels(20,10))
        XCTAssertNil(PageCrop(x: 1,y: 0,w: 1,h: 1).pixels(20,10))
        var draft = ScanDraft()
        let old = draft.start()
        let new = draft.start()
        XCTAssertFalse(draft.accept("first", id: old))
        XCTAssertFalse(draft.accept("123", id: new))
        XCTAssertFalse(draft.accept("again", id: new))
        XCTAssertTrue(draft.accept("Bank.", id: draft.start()))
        let late = draft.start()
        draft.edit("bank")
        XCTAssertFalse(draft.accept("late", id: late))
        XCTAssertEqual(draft.text, "bank")
        XCTAssertEqual(draft.raw, "Bank.")
    }

    func testSeekGeneration() {
        var state = PlaybackClock(duration: 3000)
        let first = state.play()
        state.tick(800, id: first)
        state.beginSeek()
        state.tick(1200, id: first)
        XCTAssertEqual(state.position, 800)
        state.finishSeek(9000)
        XCTAssertEqual(state.position, 3000)
        XCTAssertFalse(state.playing)
        let next = state.play()
        state.tick(1000, id: next)
        state.tick(2700, id: first)
        XCTAssertEqual(state.position, 1000)
        state.pause()
        state.tick(2900, id: next)
        XCTAssertFalse(state.playing)
        XCTAssertEqual(state.position, 1000)
        state.beginSeek()
        state.pause()
        state.finishSeek(10)
        XCTAssertEqual(state.position, 1000)
    }

    private func sample() -> AdviceSnapshot {
        AdviceSnapshot(requestID: UUID().uuidString,
            source: SourcePosition(material: "private", version: 1, range: TextRange(start: 18, length: 4)),
            sentence: "😀 bank bank river", sentenceStart: 10, target: "bank",
            candidates: [.init(key: "hidden", lemma: "bank", pos: "n", definition: "shore")],
            opening: 2, manualRevision: 0, consentRevision: 1)
    }

    func testProxyPrivacy() throws {
        var sample = sample()
        let packet = try XCTUnwrap(AdvicePacket(sample))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: packet.body) as? [String:Any])
        XCTAssertEqual(Set(json.keys), ["version","requestId","task","target","sentence","candidates"])
        XCTAssertEqual((json["target"] as? [String:Any])?["startUTF16"] as? Int, 8)
        let string = String(decoding: packet.body, as: UTF8.self)
        XCTAssertFalse(string.contains("hidden") || string.contains("private"))
        sample.sentence += String(repeating: "a", count: 500 - sample.sentence.count)
        XCTAssertNotNil(AdvicePacket(sample))
        sample.sentence += "a"
        XCTAssertNil(AdvicePacket(sample))
        sample.sentence = "😀 bank xxxx river"
        XCTAssertNil(AdvicePacket(sample))
    }

    func testProxyBudgetAndMapping() throws {
        var sample = sample()
        sample.candidates = (0...20).map { .init(key: "k\($0)", lemma: $0 == 20 ? "other" : "bank",
                                               pos: "n", definition: "sense") }
        let packet = try XCTUnwrap(AdvicePacket(sample))
        XCTAssertEqual(packet.sent.candidates.count, 20)
        XCTAssertEqual(packet.sent.candidates[1].key, "k20")
        let base = packet.body.count
        sample.candidates = packet.sent.candidates
        sample.candidates[19] = .init(key: "last", lemma: "bank", pos: "n",
                                      definition: String(repeating: "a", count: 12288 - base + 5))
        XCTAssertEqual(AdvicePacket(sample)?.body.count, 12288)
        sample.candidates[19] = .init(key: "last", lemma: "bank", pos: "n",
                                      definition: String(repeating: "a", count: 12289 - base + 5))
        XCTAssertEqual(AdvicePacket(sample)?.sent.candidates.count, 19)
    }

    func testProxyLifecycle() throws {
        var sample = sample()
        var gate = AdviceGate()
        XCTAssertNil(gate.begin(sample, approved: false))
        let packet = try XCTUnwrap(gate.begin(sample, approved: true))
        XCTAssertNil(gate.begin(sample, approved: true))
        let data = Data("{\"version\":1,\"requestId\":\"\(sample.requestID)\",\"status\":\"match\",\"candidateId\":\"c1\",\"evidence\":\"river\"}".utf8)
        XCTAssertEqual(gate.finish(packet, data: data, current: sample), .recommend(key: "hidden", evidence: "river"))
        XCTAssertNil(gate.begin(sample, approved: true))
        let fresh = self.sample()
        let second = try XCTUnwrap(gate.begin(fresh, approved: true))
        gate.cancel()
        XCTAssertEqual(gate.finish(second, data: data, current: fresh), .stale)
        sample.manualRevision += 1
        XCTAssertEqual(gate.finish(packet, data: data, current: sample), .stale)
    }
}
