#if DEBUG && targetEnvironment(simulator)
import Foundation
import CryptoKit

/// Only disposable UI test stores can consume these two verified D114 results.
/// The interceptor owns every request in its ephemeral session, including malformed ones.
final class AdviceReplay: URLProtocol, @unchecked Sendable {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-EchoCourseFlow")
        || ProcessInfo.processInfo.arguments.contains("-EchoAIError")

    static func sample(_ packet:AdvicePacket) throws -> String {
        let snapshot = packet.sent
        guard enabled else { throw ProxyTransport.Failure.invalid }
        return try classify(snapshot)
    }

    static func classify(_ snapshot:AdviceSnapshot) throws -> String {
        guard snapshot.source.range.length == 4, snapshot.target == "bank", snapshot.candidates.count == 18,
              snapshot.candidates[0].key == "bank%1:17:01::", snapshot.candidates[1].key == "bank%1:14:00::"
        else { throw ProxyTransport.Failure.invalid }
        switch (snapshot.sentence,snapshot.source.range.start - snapshot.sentenceStart) {
        case ("We sat on the bank of the river.",14): return "c1"
        case ("Later, I went to the bank to deposit cash.",21): return "c2"
        default: throw ProxyTransport.Failure.invalid
        }
    }

    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let failure = ProcessInfo.processInfo.arguments.contains("-EchoAIError")
        guard Self.enabled, let url = request.url, url.absoluteString == "https://echo-replay.invalid/v1/chat/completions",
              request.httpMethod == "POST", request.value(forHTTPHeaderField:"X-Notice-Version") == nil,
              request.value(forHTTPHeaderField:"Authorization") == "Bearer replay-only",
              let item = request.value(forHTTPHeaderField:"X-Replay-Sample"), ["c1","c2","check"].contains(item),
              let response = HTTPURLResponse(url:url,statusCode:failure && item != "check" ? 403:200,httpVersion:nil,
                                              headerFields:["Content-Type":"application/json"]) else {
            client?.urlProtocol(self,didFailWithError:URLError(.badServerResponse))
            return
        }
        let result:[String:Any]
        if failure && item != "check" {
            result = ["error":["message":"Permission denied"]]
        } else {
            let evidence = item == "c1" ? "of the river":"to deposit cash"
            let answer = item == "check" ? "OK" : #"{"status":"match","candidateId":"\#(item)","evidence":"\#(evidence)"}"#
            result = ["model":DeepSeekClient.model, "choices":[["finish_reason":"stop",
                      "message":["role":"assistant","content":answer]]]]
        }
        guard let bytes = try? JSONSerialization.data(withJSONObject:result) else {
            client?.urlProtocol(self,didFailWithError:URLError(.cannotDecodeContentData))
            return
        }
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:bytes)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// Private simulator acceptance only. No credential, provider message or user content is logged.
struct LiveAcceptance {
    let item:String
    private let snapshot:AdviceSnapshot
    private let started:Date
    private let clock:TimeInterval

    static func reserve(_ packet:AdvicePacket?) throws -> Self {
        guard let packet else { throw ProxyTransport.Failure.unavailable }
        let item = try AdviceReplay.classify(packet.sent)
        guard let fields = try JSONSerialization.jsonObject(with:packet.body) as? [String:Any],
              let choices = fields["candidates"] as? [[String:String]] else { throw ProxyTransport.Failure.invalid }
        let canonical = try JSONSerialization.data(withJSONObject:choices,options:[.sortedKeys,.withoutEscapingSlashes])
        let digest = SHA256.hash(data:canonical).map { String(format:"%02x",$0) }.joined()
        guard digest == "814ca405642783a744000b1afbeb9c95d3aa3cdb52067d17a647ae352753bb73" else {
            throw Diagnostic.candidateDigest
        }
        let folder = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,
                                                appropriateFor:nil,create:true)
        // Create exclusively BEFORE sending. Never delete after timeout, crash, or restart.
        try Data([1]).write(to:folder.appendingPathComponent("S61-\(item).used"),options:.withoutOverwriting)
        return Self(item:item,snapshot:packet.sent,started:Date(),clock:ProcessInfo.processInfo.systemUptime)
    }

    func record(_ result:Data) throws {
        guard case let .recommend(key,evidence) = snapshot.validate(result,current:snapshot),
              let index = snapshot.candidates.firstIndex(where:{ $0.key == key }) else {
            throw Diagnostic.noRecommendation
        }
        let proof:[String:Any] = [
            "model":DeepSeekClient.model,"status":200,
            "milliseconds":Int((ProcessInfo.processInfo.systemUptime - clock)*1000),
            "requestedUTC":ISO8601DateFormatter().string(from:started),
            "candidateId":"c\(index+1)","evidence":evidence
        ]
        let folder = try FileManager.default.url(for:.documentDirectory,in:.userDomainMask,
                                                appropriateFor:nil,create:true)
        let data = try JSONSerialization.data(withJSONObject:proof,options:[.sortedKeys])
        try data.write(to:folder.appendingPathComponent("S61-\(item).json"),options:.withoutOverwriting)
    }

    enum Diagnostic:Error { case candidateDigest, noRecommendation }
    static func logFailure(_ error:Error) {
        let category:String
        switch error {
        case Diagnostic.candidateDigest: category = "candidate-digest"
        case Diagnostic.noRecommendation: category = "no-recommendation"
        case ProxyTransport.Failure.rejected(let status,_): category = "http-\(status)"
        case URLError.timedOut: category = "timeout"
        case is URLError: category = "network"
        case is CancellationError: category = "cancelled"
        case is CocoaError: category = "storage-or-duplicate"
        default: category = "invalid-or-unavailable"
        }
        if let dir = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask).first {
            try? Data(category.utf8).write(to:dir.appendingPathComponent("S61-failure.txt"),options:.atomic)
        }
        NSLog("S61-live failure=%@",category)
    }
}
#endif
