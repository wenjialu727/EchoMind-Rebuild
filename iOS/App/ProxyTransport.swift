import Foundation

/// No production destination or credentials until deployment and consent are approved.
enum ProxyTransport {
    static let endpoint: URL? = nil
    enum Failure: Error { case invalid, oversized, unavailable }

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

    static func accepts(_ status: Int, type: String?, encoding: String?, count: Int) -> Bool {
        status == 200 && type?.lowercased() == "application/json"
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
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = packet.body
        request.setValue("Bearer fixture", forHTTPHeaderField: "Authorization")
        request.setValue("fixture", forHTTPHeaderField: "X-Notice-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        try Task.checkCancellation()
        let (stream,response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == url,
              accepts(http.statusCode, type: http.mimeType,
                      encoding: http.value(forHTTPHeaderField: "Content-Encoding"), count: 1),
              http.expectedContentLength <= 4096 else { throw Failure.invalid }
        var result = Data()
        for try await byte in stream {
            try Task.checkCancellation()
            guard result.count < 4096 else { throw Failure.oversized }
            result.append(byte)
        }
        guard !result.isEmpty else { throw Failure.invalid }
        return result
    }
    #endif
}
