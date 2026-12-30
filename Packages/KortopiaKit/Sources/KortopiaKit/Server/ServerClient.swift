import Foundation

/// How requests are sent; tests replace it.
public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

public enum ServerError: Error, Equatable, Sendable {
    /// No answer: no connection, or the server is down.
    case noAnswer
    /// The session has ended.
    case signedOut
    /// The server doesn't know the cursor any more.
    case startOver
    /// Any other refusal, with the server's code for it.
    case refused(status: Int, code: String?)
    /// An answer that isn't from a server like ours.
    case unreadable
}

/// Requests to the server. Doesn't know who is signed in.
struct ServerClient: Sendable {
    let server: ServerAddress
    let transport: Transport

    static let transport: Transport = { [session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)] request in
        try await session.data(for: request)
    }

    /// Nothing is kept outside our own files: no cookies and no cache.
    private static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = 20
        return configuration
    }

    /// The key must not follow to another address.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    private struct Problem: Decodable { var code: String }

    /// The body of a successful answer.
    func data(_ method: String = "GET", _ path: String, query: [URLQueryItem] = [], body: Data? = nil, key: String? = nil) async throws -> Data {
        // There is always one without a tag.
        try await answer(method, path, query: query, body: body, key: key)!.data
    }

    /// A successful answer with its ETag. With a tag, nil when what it was given with is still what the server has.
    func answer(_ method: String = "GET", _ path: String, query: [URLQueryItem] = [], body: Data? = nil, key: String? = nil,
                unless tag: String? = nil) async throws -> (data: Data, tag: String?)? {
        var request = URLRequest(url: server.url(path, query))
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if let tag { request.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await transport(request)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw ServerError.noAnswer
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(status) { return (data, (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag")) }
        if status == 304, tag != nil { return nil }
        let code = (try? JSONDecoder().decode(Problem.self, from: data))?.code
        switch status {
        // Only from the server itself, and not from something in front of it.
        case 401 where code != nil: throw ServerError.signedOut
        case 410: throw ServerError.startOver
        default: throw ServerError.refused(status: status, code: code)
        }
    }

    static func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw ServerError.unreadable }
    }
}
