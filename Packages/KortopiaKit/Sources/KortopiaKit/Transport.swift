import Foundation

/// How requests are sent; tests replace it.
public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

enum HTTP {
    static let transport: Transport = { try await URLSession.shared.data(for: $0) }

    /// The body of a 200 answer to a GET.
    static func get(_ url: URL, using transport: Transport) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("card-collection-app", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await transport(request)
        let status = (response as? HTTPURLResponse)?.statusCode
        guard status == 200 else { throw HTTPError(status: status ?? 0) }
        return data
    }
}

public struct HTTPError: Error, Equatable {
    public let status: Int
}
