import Foundation

/// Fixed DeepSeek destination. The URLProtocol override is only for isolated debug tests.
enum ProxyTransport {
    enum Failure: Error { case invalid, oversized, unavailable, rejected(Int,String) }

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForResource = 8
        config.timeoutIntervalForRequest = 8
        config.waitsForConnectivity = false
        return config
    }

    #if DEBUG && targetEnvironment(simulator)
    // Allow extra CI wall time, keeping release and regression limits unchanged.
    static func liveConfiguration() -> URLSessionConfiguration {
        let config = configuration()
        config.timeoutIntervalForResource = 25
        config.timeoutIntervalForRequest = 25
        return config
    }
    #endif

    static func accepts(_ status: Int, type: String?, encoding: String?, count: Int, charset:String? = nil) -> Bool {
        status == 200 && type?.lowercased() == "application/json"
            && (charset == nil || charset?.lowercased() == "utf-8")
            && (encoding == nil || encoding?.lowercased() == "identity") && (1...32768).contains(count)
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    #if DEBUG
    static func probe(_ packet: AdvicePacket, interceptor: URLProtocol.Type) async throws -> Data {
        guard let url = URL(string: "https://example.invalid/v1/chat/completions") else { throw Failure.unavailable }
        let config = configuration()
        config.protocolClasses = [interceptor]
        return try await send(packet,to:url,config:config,token:"fixture",replay:false)
    }
    #endif

    @MainActor static func submit(_ packet:AdvicePacket) async throws -> Data {
        try Task.checkCancellation()
        guard let site = AdviceDeployment.approved,site.verified,
              AdviceAccess.shared.permits(site.notice),
              AdviceAccess.shared.record?.generation == packet.original.consentRevision,
              let reader = AdviceAccess.shared.reader, reader.advising,
              reader.adviceSnapshot(id:packet.original.requestID,generation:packet.original.consentRevision) == packet.original,
              let token = site.session() else { throw Failure.unavailable }
        return try await dispatch(packet,site:site,key:token)
    }

    @MainActor static func testConnection(key:String) async throws {
        try Task.checkCancellation()
        guard let site = AdviceDeployment.approved,site.verified else { throw Failure.unavailable }
        _ = try await dispatch(nil,site:site,key:key)
    }

    @MainActor private static func dispatch(_ packet:AdvicePacket?,site:AdviceDeployment,key:String) async throws -> Data {
        guard !key.isEmpty, key.utf8.count <= 512, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw Failure.invalid
        }
        if site.replay {
            #if DEBUG && targetEnvironment(simulator)
            guard AdviceReplay.enabled, key == "replay-only",
                  site.url.absoluteString == "https://echo-replay.invalid/v1/chat/completions" else { throw Failure.unavailable }
            #else
            throw Failure.unavailable
            #endif
        } else {
            guard site.url.absoluteString == DeepSeekClient.endpoint, site.notice == "deepseek-byok-v1" else { throw Failure.unavailable }
        }
        #if DEBUG && targetEnvironment(simulator)
        if AdviceDeployment.live {
            do {
                guard !site.replay, !AdviceReplay.enabled else { throw Failure.unavailable }
                let trial = try LiveAcceptance.reserve(packet)
                let result = try await send(packet,to:site.url,config:liveConfiguration(),token:key,replay:false)
                try Task.checkCancellation()
                try trial.record(result)
                return result
            } catch {
                LiveAcceptance.logFailure(error)
                throw error
            }
        }
        #endif
        return try await send(packet,to:site.url,config:configuration(),token:key,replay:site.replay)
    }

    private static func send(_ packet:AdvicePacket?,to url:URL,config:URLSessionConfiguration,
                             token:String,replay:Bool) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try DeepSeekClient.body(packet)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        #if DEBUG && targetEnvironment(simulator)
        if replay {
            config.protocolClasses = [AdviceReplay.self]
            request.setValue(try packet.map(AdviceReplay.sample) ?? "check",forHTTPHeaderField:"X-Replay-Sample")
        }
        #endif
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        try Task.checkCancellation()
        let (stream,response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url,
              [200,400,401,402,403,408,413,415,429,500,502,503,504].contains(http.statusCode) else { throw Failure.invalid }
        let status = http.statusCode == 408 ? 504 : http.statusCode
        guard accepts(200,type:http.mimeType, encoding:http.value(forHTTPHeaderField:"Content-Encoding"),
                      count:1,charset:http.textEncodingName), http.expectedContentLength <= 32768 else {
            if status != 200 { throw Failure.rejected(status == 402 ? 429 : status,DeepSeekClient.refusal(status,data:Data())) }
            throw Failure.invalid
        }
        var result = Data()
        for try await byte in stream {
            try Task.checkCancellation()
            guard result.count < 32768 else { throw Failure.oversized }
            result.append(byte)
        }
        try Task.checkCancellation()
        guard status == 200 else {
            throw Failure.rejected(status == 402 ? 429 : status,DeepSeekClient.refusal(status,data:result))
        }
        return try DeepSeekClient.normalize(result,packet:packet)
    }
}
