#if os(iOS)
import Foundation

/// Restringe os destinos da chave. Erros de rede e respostas brutas não aparecem na interface nem em logs.
final class GoogleTransport: NSObject, GeminiTransport, URLSessionTaskDelegate, @unchecked Sendable {
    static let host = "generativelanguage.googleapis.com"
    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 40
        config.timeoutIntervalForResource = 85
        return config
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func signedRequest(_ request: RequestBody, key: String) throws -> URLRequest {
        let path = request.path
        let prefix = "v1beta/models/"
        let suffix = ":generateContent"
        let allowed = path == "v1beta/auth_tokens" ||
            (path.hasPrefix(prefix) && path.hasSuffix(suffix) &&
             GeminiWire.validModel(String(path.dropFirst(prefix.count).dropLast(suffix.count))))
        guard allowed, let url = URL(string: "https://\(host)/" + path), url.host == host, url.query == nil,
              !key.isEmpty, key.count < 512, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw AssistantError.unauthorized
        }
        var post = URLRequest(url: url)
        post.httpMethod = "POST"
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        post.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        post.httpBody = request.body
        return post
    }

    func send(_ request: RequestBody, key: String) async throws -> HTTPResult {
        let post = try Self.signedRequest(request, key: key)
        let session = URLSession(configuration: Self.configuration(), delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (data, response) = try await session.data(for: post)
            guard let http = response as? HTTPURLResponse, data.count < 6_000_000 else { throw AssistantError.malformed }
            return HTTPResult(status: http.statusCode, data: data)
        } catch is CancellationError { throw CancellationError() }
        catch let error as AssistantError { throw error }
        catch {
            if Task.isCancelled { throw CancellationError() }
            throw AssistantError.network
        }
    }
}
#endif
