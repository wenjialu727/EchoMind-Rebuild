import SwiftUI
import AVFoundation
import UIKit
import XCTest
@testable import EchoMind

final class ServiceTests: XCTestCase {
    @MainActor
    func testVisionPrintedEnglish() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 400), format: format)
        let lines = ["We sat on the bank of the river.", "The water was clear."]
        let png = renderer.pngData { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0,y: 0,width: 1600,height: 400))
            for (i,line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 80, y: 75 + i * 110),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 78), .foregroundColor: UIColor.black])
            }
        }
        let source = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        source.name = "07-printed"
        source.lifetime = .keepAlways
        add(source)
        let scanner = PrintedScanner()
        let full = PageCrop(x: 0,y: 0,w: 1,h: 1)
        do {
            _ = try await scanner.read(Data(), crop: full, turns: 0)
            XCTFail("Corrupt input")
        } catch ScanFailure.image {}
        let result = try await scanner.read(png, crop: full, turns: 0)
        XCTAssertEqual(result.split(whereSeparator: \.isNewline).map(String.init), lines)
        var draft = ScanDraft()
        let token = draft.start()
        XCTAssertTrue(draft.accept(result, id: token))
        draft.edit("Corrected")
        XCTAssertEqual(draft.raw, result)
        XCTAssertEqual(draft.text, "Corrected")
        try await checkImageDraft(png,result)
    }

    // Render the actual editor with a private store and the Vision output, without touching Photos.
    @MainActor private func checkImageDraft(_ png:Data,_ recognized:String) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = try UserStore.installed(in:root)
        let photo = try store.bindPhoto(TextDraft(),data:png,region:PhotoRegion(),body:recognized)
        let flow = TextFlow()
        try flow.photo.restore(store.draftPhoto(photo),asset:photo.asset_id)
        flow.edit(photo)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene:scene)
        let controller = UIHostingController(rootView:TextImportPage().environment(flow).environment(StudyData()))
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        for _ in 0..<40 {
            window.layoutIfNeeded()
            if flow.editor?.window != nil { break }
            try await Task.sleep(for:.milliseconds(50))
        }
        XCTAssertEqual(flow.editor?.text,recognized)
        let image = UIGraphicsImageRenderer(bounds:window.bounds).image { _ in
            window.drawHierarchy(in:window.bounds,afterScreenUpdates:true)
        }
        let proof = XCTAttachment(data:try XCTUnwrap(image.pngData()),uniformTypeIdentifier:"public.png")
        proof.name = "18-ocr"
        proof.lifetime = .keepAlways
        add(proof)
        let updated = try store.persist(photo,title:"",body:recognized + " A short walk.")
        guard case .saved(let doc) = try store.submit(updated,study:false) else { return XCTFail() }
        XCTAssertEqual(try store.materialPhoto(doc.id).data,png)
        XCTAssertEqual(doc.body,updated.body)
    }

    @MainActor
    func testAudioResourceSelection() throws {
        let path = FileManager.default.temporaryDirectory
        let a = path.appendingPathComponent("A01-v1.wav")
        let b = path.appendingPathComponent("A01-v1.m4a")
        XCTAssertNil(ListeningResource.resolve("A01-v1",[]))
        XCTAssertNil(ListeningResource.resolve("A01-v1",[a,b]))
        XCTAssertNil(ListeningResource.resolve("A01-v2",[a]))
        XCTAssertNil(ListeningResource.resolve("A01-v1",[path.appendingPathComponent("other.wav")]))
        XCTAssertEqual(ListeningResource.resolve("A01-v1",[a]),a)
        XCTAssertEqual(ListeningResource.resolve("A01-v1",[b]),b)
        let media = Data("sample".utf8)
        let script = "A book."
        let manifest = try JSONSerialization.data(withJSONObject:[
            "title":"Sample","transcript":script,"sha256":ListeningManifest.digest(media),
            "textSHA256":ListeningManifest.digest(Data(script.utf8))
        ])
        let pair = try XCTUnwrap(ListeningManifest.verified(manifest,media:media))
        XCTAssertEqual(pair.transcript,script)
        XCTAssertNil(ListeningManifest.verified(manifest,media:Data("changed".utf8)))
        XCTAssertNil(ListeningManifest.verified(Data("{}".utf8),media:media))
        let changed = try JSONSerialization.data(withJSONObject:[
            "title":"Sample","transcript":"Another book.","sha256":ListeningManifest.digest(media),
            "textSHA256":ListeningManifest.digest(Data(script.utf8))
        ])
        XCTAssertNil(ListeningManifest.verified(changed,media:media))
        XCTAssertTrue(pair.matches(key:pair.key,body:script))
        XCTAssertFalse(pair.matches(key:"A01-v1",body:script))
        XCTAssertFalse(pair.matches(key:pair.key,body:"Another book."))
        let source = try XCTUnwrap(ReadingBook.audioSample)
        if let active = ListeningResource.active {
            XCTAssertTrue(active.matches(key:source.audioKey,body:source.doc.body))
            XCTAssertFalse(active.matches(key:"A01-v1",body:source.doc.body))
        } else {
            XCTAssertNil(ListeningResource.url)
            XCTAssertEqual(source.doc.body,ReadingBook.sample?.doc.body)
        }
    }

    @MainActor
    func testLocalPlayer() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let player = LocalPlayer()
        XCTAssertThrowsError(try player.open(url))
        do {
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000))
            buffer.frameLength = 48000
            let samples = try XCTUnwrap(buffer.floatChannelData)[0]
            for i in 0..<48000 { samples[i] = i % 1600 == 0 ? 0.003 : 0 }
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }
        try player.open(url)
        XCTAssertEqual(player.clock.duration, 3000, accuracy: 10)
        let token = try player.play()
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(100))
            player.refresh(token)
            if player.clock.position > 0 { break }
        }
        XCTAssertGreaterThan(player.clock.position, 0)
        player.beginSeek()
        player.finishSeek(1450)
        player.refresh(token)
        XCTAssertEqual(player.clock.position, 1450, accuracy: 10)
        XCTAssertFalse(player.clock.playing)
        let events: [(Notification.Name,[String:UInt])] = [
            (UIApplication.didEnterBackgroundNotification, [:]),
            (AVAudioSession.interruptionNotification, [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]),
            (AVAudioSession.routeChangeNotification, [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue])
        ]
        for (name,info) in events {
            _ = try player.play()
            NotificationCenter.default.post(name: name, object: nil, userInfo: info)
            for _ in 0..<20 where player.clock.playing { try await Task.sleep(for: .milliseconds(50)) }
            NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue])
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertFalse(player.clock.playing)
            XCTAssertFalse(player.audible)
        }
        try Data([1,2,3]).write(to: url, options: .atomic)
        XCTAssertThrowsError(try player.open(url))
        XCTAssertFalse(player.audible)
    }

    @MainActor
    func testProxyIsolation() async throws {
        let snapshot = AdviceSnapshot(requestID: "d21946c7-0c4b-418b-9923-962e77aa31bc",
            source: SourcePosition(material: "private", version: 1, range: TextRange(start: 0, length: 4)),
            sentence: "bank by the river", sentenceStart: 0, target: "bank",
            candidates: [.init(key: "k", lemma: "bank", pos: "n", definition: "shore")],
            opening: 1, manualRevision: 0, consentRevision: 1)
        let packet = try XCTUnwrap(AdvicePacket(snapshot))
        let body = try DeepSeekClient.body(packet)
        let wire = try XCTUnwrap(JSONSerialization.jsonObject(with:body) as? [String:Any])
        XCTAssertEqual(wire["model"] as? String, "deepseek-flash")
        XCTAssertEqual((wire["thinking"] as? [String:String])?["type"],"disabled")
        XCTAssertEqual((wire["response_format"] as? [String:String])?["type"],"json_object")
        let probe = try XCTUnwrap(JSONSerialization.jsonObject(with:DeepSeekClient.body(nil)) as? [String:Any])
        XCTAssertNil(probe["response_format"])
        XCTAssertEqual((probe["thinking"] as? [String:String])?["type"],"disabled")
        #if DEBUG && targetEnvironment(simulator)
        XCTAssertThrowsError(try LiveAcceptance.reserve(packet))
        XCTAssertThrowsError(try LiveAcceptance.reserve(nil))
        #endif
        let messages = try XCTUnwrap(wire["messages"] as? [[String:String]])
        XCTAssertEqual(wire["temperature"] as? Int,0)
        XCTAssertTrue(messages[0]["content"]?.contains("NEVER include the target") == true)
        let sent = try XCTUnwrap(messages.last?["content"])
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(sent.utf8)) as? [String:Any])
        XCTAssertEqual(Set(fields.keys),["sentence","target","candidates"])
        XCTAssertFalse(sent.contains(snapshot.requestID))
        XCTAssertFalse(sent.contains(snapshot.source.material))
        XCTAssertFalse(String(decoding:try DeepSeekClient.body(nil),as:UTF8.self).contains(snapshot.sentence))
        func parse(_ answer:String,finish:String = "stop",model:String = "deepseek-flash") throws -> AdviceResult {
            let raw = try JSONSerialization.data(withJSONObject:[
                "model":model,"choices":[["finish_reason":finish,
                "message":["role":"assistant","content":answer]]]])
            let data = try DeepSeekClient.normalize(raw,packet:packet)
            return snapshot.validate(data,current:snapshot)
        }
        let good = #"{"status":"match","candidateId":"c1","evidence":"river"}"#
        XCTAssertEqual(try parse(good), .recommend(key:"k",evidence:"river"))
        XCTAssertEqual(try parse(#"{"status":"no_match"}"#),.noMatch)
        XCTAssertThrowsError(try parse(good,model:"deepseek-v4-pro"))
        XCTAssertThrowsError(try parse(good,finish:"length"))
        XCTAssertThrowsError(try parse(good.replacingOccurrences(of:"c1",with:"c2")))
        XCTAssertThrowsError(try parse(good.replacingOccurrences(of:"river",with:"bank")))
        XCTAssertThrowsError(try parse(good.replacingOccurrences(of:"river",with:"invented")))
        XCTAssertThrowsError(try parse(good.replacingOccurrences(of:"river",with:"bank by the river")))
        XCTAssertThrowsError(try parse(#"{"status":"uncertain","status":"no_match"}"#))
        XCTAssertThrowsError(try parse(#"{"status":"match","candidateId":"c1","evidence":"river","version":1}"#))
        XCTAssertEqual(DeepSeekClient.refusal(403,data:Data()),"denied")
        XCTAssertEqual(DeepSeekClient.refusal(429,data:Data()),"rate")
        XCTAssertEqual(DeepSeekClient.refusal(402,data:Data()),"budget_exhausted")
        let quota = Data(#"{"error":{"code":"insufficient_quota"}}"#.utf8)
        XCTAssertEqual(DeepSeekClient.refusal(429,data:quota),"budget_exhausted")
        XCTAssertThrowsError(try DeepSeekClient.normalize(Data(repeating:0,count:32769),packet:packet))
        let reply = try await ProxyTransport.probe(packet, interceptor: FixtureProtocol.self)
        XCTAssertEqual(snapshot.validate(reply, current: snapshot), .uncertain)
        for code in [400,401,403,409,413,415,429,502,503,504] {
            XCTAssertFalse(ProxyTransport.accepts(code, type: "application/json", encoding: nil, count: 10))
        }
        let config = ProxyTransport.configuration()
        XCTAssertNil(config.urlCache)
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertNil(config.urlCredentialStorage)
        XCTAssertEqual(config.timeoutIntervalForResource, 8)
        XCTAssertEqual(config.timeoutIntervalForRequest, 8)
        #if DEBUG && targetEnvironment(simulator)
        let acceptance = ProxyTransport.liveConfiguration()
        XCTAssertEqual(acceptance.timeoutIntervalForRequest,25)
        XCTAssertEqual(acceptance.timeoutIntervalForResource,25)
        XCTAssertNil(acceptance.urlCache)
        XCTAssertEqual(ProxyTransport.configuration().timeoutIntervalForResource,8)
        #endif
        XCTAssertEqual(DeepSeekClient.endpoint,"https://api.deepseek.com/chat/completions")
        XCTAssertFalse(ProxyTransport.accepts(302, type: "application/json", encoding: nil, count: 10))
        XCTAssertFalse(ProxyTransport.accepts(200, type: "text/html", encoding: nil, count: 10))
        XCTAssertFalse(ProxyTransport.accepts(200, type: "application/json", encoding: "gzip", count: 10))
        XCTAssertFalse(ProxyTransport.accepts(200, type: "application/json", encoding: nil, count: 32769))
        XCTAssertTrue(ProxyTransport.accepts(200, type: "application/json", encoding: nil, count: 32768))
    }

    @MainActor
    func testVoiceActions() throws {
        let view = ReaderTextView(readerFrame: CGRect(x: 0,y: 0,width: 390,height: 540))
        let index = ReadingIndex(text: "bank bank", material: "m", version: 2)
        view.apply(index: index, saved: [:], selected: nil, size: 20)
        XCTAssertEqual(view.accessibilityCustomActions?.map(\.name),
                       ["下一个词并查词","上一个词并查词"])
        var hit: TextRange?
        view.choose = { hit = $0 }
        XCTAssertTrue(view.moveWord(forward: true))
        XCTAssertEqual(hit?.start, 0)
        view.apply(index: index, saved: [:], selected: hit, size: 20)
        XCTAssertTrue(view.moveWord(forward: true))
        XCTAssertEqual(hit?.start, 5)
    }
}

private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, url.host == "example.invalid", request.httpMethod == "POST",
              request.value(forHTTPHeaderField: "X-Notice-Version") == nil,
              request.url?.path == "/v1/chat/completions",
              request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture",
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                             headerFields: ["Content-Type":"application/json"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let json = #"{"model":"deepseek-flash","choices":[{"finish_reason":"stop","message":{"role":"assistant","content":"{\"status\":\"uncertain\"}"}}]}"#
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
