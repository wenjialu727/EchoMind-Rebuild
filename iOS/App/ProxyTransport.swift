import Foundation

/// No production destination or credentials until deployment and consent are approved.
enum ProxyTransport {
    static let endpoint = AdviceDeployment.approved?.url
    enum Failure: Error { case invalid, oversized, unavailable, rejected(Int,String) }

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForResource = 12
        config.timeoutIntervalForRequest = 12
        config.waitsForConnectivity = false
        return config
    }

    static func accepts(_ status: Int, type: String?, encoding: String?, count: Int, charset:String? = nil) -> Bool {
        status == 200 && type?.lowercased() == "application/json"
            && (charset == nil || charset?.lowercased() == "utf-8")
            && (encoding == nil || encoding?.lowercased() == "identity") && (1...4096).contains(count)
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
        guard let url = URL(string: "https://example.invalid/v1/disambiguations") else { throw Failure.unavailable }
        let config = configuration()
        config.protocolClasses = [interceptor]
        return try await send(packet,to:url,config:config,token:"fixture",notice:"fixture")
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
        return try await send(packet,to:site.url,config:configuration(),token:token,notice:site.notice)
    }

    private static func send(_ packet:AdvicePacket,to url:URL,config:URLSessionConfiguration,
                             token:String,notice:String) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = packet.body
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue(notice, forHTTPHeaderField: "X-Notice-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        #if DEBUG && targetEnvironment(simulator)
        if notice == "replay-d114-v1" {
            config.protocolClasses = [AdviceReplay.self]
            request.setValue(packet.original.requestID,forHTTPHeaderField:"X-Replay-ID")
            request.setValue(try AdviceReplay.sample(packet),forHTTPHeaderField:"X-Replay-Sample")
        }
        #endif
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        try Task.checkCancellation()
        let (stream,response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url,
              [200,400,401,403,409,413,415,429,502,503,504].contains(http.statusCode),
              accepts(200, type: http.mimeType,
                      encoding: http.value(forHTTPHeaderField: "Content-Encoding"), count: 1, charset:http.textEncodingName),
              http.expectedContentLength <= 4096 else { throw Failure.invalid }
        var result = Data()
        for try await byte in stream {
            try Task.checkCancellation()
            guard result.count < 4096 else { throw Failure.oversized }
            result.append(byte)
        }
        guard !result.isEmpty else { throw Failure.invalid }
        guard http.statusCode == 200 else {
            struct Refusal: Decodable { let version:Int; let code:String; let requestId:String? }
            let refusal = try? JSONDecoder().decode(Refusal.self,from:result)
            guard let refusal,refusal.version == 1,
                  refusal.requestId == nil || refusal.requestId == packet.original.requestID else {
                throw Failure.invalid
            }
            throw Failure.rejected(http.statusCode,refusal.code)
        }
        return result
    }
}
