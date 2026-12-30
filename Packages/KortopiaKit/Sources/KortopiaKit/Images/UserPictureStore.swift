import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The user's own profile picture: a small copy on the phone of what the provider they sign in with has.
///
/// The provider is another server than ours, and whoever has the address can load the picture: it gets nothing of the session, and the
/// address is never logged or put in an error.
public actor UserPictureStore {
    public enum Reason: Sendable { case opened, settings }

    public enum Answer: Equatable, Sendable {
        case same
        /// The copy to show from now on. Nil: there is none any more.
        case changed(Data?)
    }

    /// How long until it is loaded again: the picture can become another while the address stays the same.
    private static let day: TimeInterval = 86_400, whileInSettings: TimeInterval = 15 * 60
    static let mostBytes = 10 * 1_048_576
    private static let mostPixels = 64_000_000
    /// The copy's side.
    private static let side = 192

    /// The one file, so that the copy and what is known about it can't disagree.
    private struct Record: Codable {
        var address: String
        var looked: Date
        /// Of what came, not of the copy.
        var hash: Data?
        var etag: String?
        var lastModified: String?
        /// Nil: there was no picture there.
        var picture: Data?
    }

    private enum Loaded {
        case picture(Data, etag: String?, lastModified: String?)
        case notModified(etag: String?, lastModified: String?)
        /// No answer worth anything: asked again next time.
        case later
        case nothing
    }

    private struct Me: Decodable {
        var id: String
        var picture: String?
    }

    private let folder: URL
    private let server: ServerConnection
    private let now: @Sendable () -> Date
    private let configuration: URLSessionConfiguration
    private let mostBytes: Int
    private var session: URLSession?
    private var running: Task<Answer, Never>?
    private var stopped = false

    init(folder: URL, server: ServerConnection, now: @escaping @Sendable () -> Date = { Date() },
         configuration: URLSessionConfiguration = UserPictureStore.configuration, mostBytes: Int = UserPictureStore.mostBytes) {
        self.folder = folder
        self.server = server
        self.now = now
        self.configuration = configuration
        self.mostBytes = mostBytes
    }

    deinit { session?.invalidateAndCancel() }

    /// Nothing is kept outside our own file: no cache, no cookies and no passwords.
    static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        return configuration
    }

    private nonisolated var file: URL { folder.appending(path: "picture.plist") }

    private nonisolated func record() -> Record? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? PropertyListDecoder().decode(Record.self, from: data)
    }

    /// The copy on the phone, for the first render.
    public nonisolated func saved() -> Data? { record()?.picture }

    /// Asks the server where the picture is, and loads it when it is time to.
    public func look(_ reason: Reason) async -> Answer {
        // One at a time: the next one sees what this one saved.
        while let running { _ = await running.value }
        guard !stopped else { return .same }
        let task = Task(priority: .low) {
            let answer = await ask(reason)
            running = nil
            return answer
        }
        running = task
        return await task.value
    }

    /// For good, before the user is signed out. When it returns nothing is written any more.
    public func stop() async {
        stopped = true
        running?.cancel()
        _ = await running?.value
        // Only now: a request made with an invalidated session is a crash.
        session?.invalidateAndCancel()
    }

    private func ask(_ reason: Reason) async -> Answer {
        guard let me: Me = try? await server.get("/me"), me.id == server.account.user.id, !stopped else { return .same }
        guard let address = me.picture, let url = URL(string: address), Self.allowed(url) else {
            guard FileManager.default.fileExists(atPath: file.path) else { return .same }
            try? FileManager.default.removeItem(at: file)
            return .changed(nil)
        }
        let before = record(), same = before?.address == address ? before : nil
        if let same {
            let limit = same.picture != nil && reason == .settings ? Self.whileInSettings : Self.day
            // In the future: the clock has been set back.
            guard !(0...limit).contains(now().timeIntervalSince(same.looked)) else { return .same }
        }
        // Only with something to compare with can the answer be that nothing is new.
        let known = same.flatMap { $0.picture != nil && ($0.etag ?? $0.lastModified) != nil ? $0 : nil }
        let loaded = await load(url, unless: known)
        guard !stopped else { return .same }
        switch loaded {
        case .later:
            return .same
        case .notModified(let etag, let lastModified):
            guard var record = same else { return .same }
            (record.looked, record.etag, record.lastModified) = (now(), etag ?? record.etag, lastModified ?? record.lastModified)
            save(record)
            return .same
        case .picture(let data, let etag, let lastModified):
            let hash = Data(SHA256.hash(data: data))
            var record = Record(address: address, looked: now(), hash: hash, etag: etag, lastModified: lastModified)
            if before?.hash == hash, let kept = before?.picture {
                record.picture = kept
                save(record)
                return .same
            }
            guard let copy = Self.copy(of: data) else { return none(at: address, instead: before) }
            record.picture = copy
            save(record)
            return .changed(copy)
        case .nothing:
            return none(at: address, instead: before)
        }
    }

    /// There is no picture at the address: remembered, so that it isn't asked for again before a day has passed.
    private func none(at address: String, instead before: Record?) -> Answer {
        // First, so that it goes also when nothing can be written.
        try? FileManager.default.removeItem(at: file)
        save(Record(address: address, looked: now()))
        return before?.picture == nil ? .same : .changed(nil)
    }

    /// If the disk is full the picture is still shown; it is loaded again next time.
    private func save(_ record: Record) {
        _ = AccountStore.withoutBackup(folder)
        try? PropertyListEncoder.binary.encode(record).write(to: file, options: .atomic)
    }

    private static func allowed(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host()?.isEmpty == false && url.user() == nil && url.password() == nil
    }

    /// Made from the address alone: nothing of our server or the session can come along.
    private func load(_ url: URL, unless known: Record?) async -> Loaded {
        var request = URLRequest(url: url)
        if let etag = known?.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        if let date = known?.lastModified { request.setValue(date, forHTTPHeaderField: "If-Modified-Since") }
        let session = session ?? URLSession(configuration: configuration, delegate: OnlyHTTPS(), delegateQueue: nil)
        self.session = session
        do {
            let (bytes, response) = try await session.bytes(for: request)
            // What isn't wanted isn't downloaded either.
            defer { bytes.task.cancel() }
            bytes.task.priority = URLSessionTask.lowPriority
            guard let response = response as? HTTPURLResponse else { return .nothing }
            let etag = response.value(forHTTPHeaderField: "ETag"), lastModified = response.value(forHTTPHeaderField: "Last-Modified")
            switch response.statusCode {
            case 200: break
            case 304 where known != nil: return .notModified(etag: etag, lastModified: lastModified)
            case 408, 429, 500...599: return .later
            default: return .nothing
            }
            guard response.expectedContentLength <= mostBytes else { return .nothing }
            var data: [UInt8] = []
            data.reserveCapacity(max(Int(response.expectedContentLength), 65_536))
            for try await byte in bytes {
                guard data.count < mostBytes else { return .nothing }
                data.append(byte)
            }
            return .picture(Data(data), etag: etag, lastModified: lastModified)
        } catch {
            // Round in circles is an answer too.
            return (error as? URLError)?.code == .httpTooManyRedirects ? .nothing : .later
        }
    }

    /// A small square PNG from the middle of the picture, the right way up. Nil if it isn't a picture, or one to show.
    private static func copy(of data: Data) -> Data? {
        // The size is read first: something enormous is never decoded.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= mostPixels / height else { return nil }
        let scale = min(1, Double(side) / Double(min(width, height)))
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: Int((Double(max(width, height)) * scale).rounded(.up))]
        guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let square = min(small.width, small.height), size = min(square, side)
        let middle = CGRect(x: (small.width - square) / 2, y: (small.height - square) / 2, width: square, height: square)
        guard let cut = small.cropping(to: middle), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let pixels = context.data else { return nil }
        context.interpolationQuality = .high
        context.draw(cut, in: CGRect(x: 0, y: 0, width: size, height: size))
        // All transparent would be an empty circle.
        let bytes = UnsafeRawBufferPointer(start: pixels, count: size * size * 4)
        guard stride(from: 3, to: bytes.count, by: 4).contains(where: { bytes[$0] != 0 }), let image = context.makeImage() else { return nil }
        let png = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? png as Data : nil
    }

    /// Redirects are followed only to https, and take no secrets along.
    private final class OnlyHTTPS: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            guard let url = request.url, UserPictureStore.allowed(url) else { return nil }
            var request = request
            for header in ["Authorization", "Cookie", "Proxy-Authorization"] { request.setValue(nil, forHTTPHeaderField: header) }
            return request
        }
    }
}

private extension PropertyListEncoder {
    static var binary: PropertyListEncoder {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return encoder
    }
}
