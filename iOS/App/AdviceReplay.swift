#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Only disposable UI test stores can consume these two verified D114 results.
/// The interceptor owns every request in its ephemeral session, including malformed ones.
final class AdviceReplay: URLProtocol, @unchecked Sendable {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-EchoCourseFlow")
        || ProcessInfo.processInfo.arguments.contains("-EchoAIError")

    static func sample(_ packet:AdvicePacket) throws -> String {
        let snapshot = packet.sent
        guard enabled, snapshot.target == "bank", snapshot.candidates.count == 18,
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
        guard Self.enabled, let url = request.url, url.absoluteString == "https://echo-replay.invalid/v1/disambiguations",
              request.httpMethod == "POST", request.value(forHTTPHeaderField:"X-Notice-Version") == "replay-d114-v1",
              request.value(forHTTPHeaderField:"Authorization") == "Bearer replay-only",
              let id = request.value(forHTTPHeaderField:"X-Replay-ID"), UUID(uuidString:id) != nil,
              let item = request.value(forHTTPHeaderField:"X-Replay-Sample"), ["c1","c2"].contains(item),
              let response = HTTPURLResponse(url:url,statusCode:failure ? 503:200,httpVersion:nil,
                                              headerFields:["Content-Type":"application/json"]) else {
            client?.urlProtocol(self,didFailWithError:URLError(.badServerResponse))
            return
        }
        var result:[String:Any] = ["version":1,"requestId":id]
        if failure { result["code"] = "upstream_network" }
        else {
            result["status"] = "match"
            result["candidateId"] = item
            result["evidence"] = item == "c1" ? "of the river":"to deposit cash"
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
#endif
