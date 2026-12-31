import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import os
@testable import KortopiaKit

private typealias RGB = (red: Int, green: Int, blue: Int)
private let red: RGB = (255, 0, 0), green: RGB = (0, 255, 0), blue: RGB = (0, 0, 255)

/// One colour, with parts of it painted over. From the top left.
private func image(_ width: Int, _ height: Int, _ colour: RGB = red, parts: [(CGRect, RGB)] = [], _ type: UTType = .png, orientation: Int = 1) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for (rect, colour) in [(CGRect(x: 0, y: 0, width: width, height: height), colour)] + parts {
        context.setFillColor(CGColor(srgbRed: CGFloat(colour.red) / 255, green: CGFloat(colour.green) / 255, blue: CGFloat(colour.blue) / 255, alpha: 1))
        context.fill(CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
    }
    return encoded([context.makeImage()!], type, orientation: orientation)
}

private func encoded(_ frames: [CGImage], _ type: UTType, orientation: Int = 1) -> Data {
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, frames.count, nil)!
    for frame in frames { CGImageDestinationAddImage(destination, frame, [kCGImagePropertyOrientation: orientation] as CFDictionary) }
    CGImageDestinationFinalize(destination)
    return data as Data
}

private func decoded(_ data: Data) -> CGImage? {
    CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
}

/// The colour at a place given in parts of the width and height, from the top left.
private func colour(_ data: Data, _ x: Double, _ y: Double) -> RGB {
    guard let image = decoded(data) else { return (-1, -1, -1) }
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let one = image.cropping(to: CGRect(x: Int(Double(image.width - 1) * x), y: Int(Double(image.height - 1) * y), width: 1, height: 1))!
    context.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
}

private func isAbout(_ a: RGB, _ b: RGB) -> Bool { abs(a.red - b.red) < 40 && abs(a.green - b.green) < 40 && abs(a.blue - b.blue) < 40 }

/// A real PNG of any size, all black, without the memory it would take to draw it: a bit for each pixel.
private func hugePNG(_ width: Int, _ height: Int) -> Data {
    func number(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
    func chunk(_ name: String, _ content: Data) -> Data {
        var crc: UInt32 = 0xffff_ffff
        for byte in Data(name.utf8) + content {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xedb8_8320 : crc >> 1 }
        }
        return number(UInt32(content.count)) + Data(name.utf8) + content + number(~crc)
    }
    let length = (1 + (width + 7) / 8) * height
    let packed = try! (Data(count: length) as NSData).compressed(using: .zlib) as Data
    // What zlib puts around it; the checksum of only zeros is their number.
    let pixels = Data([0x78, 0x9c]) + packed + number(UInt32(length % 65521) << 16 | 1)
    return Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) + chunk("IHDR", number(UInt32(width)) + number(UInt32(height)) + Data([1, 0, 0, 0, 0]))
        + chunk("IDAT", pixels) + chunk("IEND", Data())
}

/// What the provider does with a request.
private struct Reply: Sendable {
    var status = 200
    var headers: [String: String] = [:]
    var body = Data()
    var error: URLError.Code?
    var delay: TimeInterval = 0
    /// The body is left open, as when there is more to come.
    var endless = false
}

/// A provider of its own for each test, under a host name of its own.
private final class Provider: Sendable {
    static let all = OSAllocatedUnfairLock(initialState: [String: Provider]())

    let host = "\(UUID().uuidString.lowercased()).example.org"
    let state = OSAllocatedUnfairLock(initialState: (replies: [String: Reply](), asked: [URLRequest](), answered: [URLRequest]()))

    init() { Self.all.withLock { $0[host] = self } }

    var address: String { "https://\(host)/picture.png" }
    var asked: [URLRequest] { state.withLock { $0.asked } }
    /// The requests whose answer was delivered. Empty while a loading is stopped before its answer comes.
    var answered: [URLRequest] { state.withLock { $0.answered } }

    func gives(_ reply: Reply, at path: String = "/picture.png") { state.withLock { $0.replies[path] = reply } }
    func has(_ picture: Data, headers: [String: String] = [:]) { gives(Reply(headers: headers, body: picture)) }
}

private final class PretendProtocol: URLProtocol, @unchecked Sendable {
    private let stopped = OSAllocatedUnfairLock(initialState: false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { stopped.withLock { $0 = true } }

    override func startLoading() {
        let url = request.url!
        guard let provider = Provider.all.withLock({ $0[url.host()!] }) else { return fail(.cannotFindHost) }
        let reply = provider.state.withLock { state in
            state.asked.append(request)
            return state.replies[url.path] ?? Reply(status: 404)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + reply.delay) { [self] in
            guard !stopped.withLock({ $0 }) else { return }
            provider.state.withLock { $0.answered.append(request) }
            if let code = reply.error { return fail(code) }
            let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!
            if let location = reply.headers["Location"] {
                var next = request
                next.url = URL(string: location, relativeTo: url)!.absoluteURL
                // As a careless client would carry them along.
                for header in ["Authorization", "Cookie", "Proxy-Authorization"] { next.setValue("secret", forHTTPHeaderField: header) }
                client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
            client?.urlProtocol(self, didLoad: reply.body)
            if !reply.endless { client?.urlProtocolDidFinishLoading(self) }
        }
    }

    private func fail(_ code: URLError.Code) { client?.urlProtocol(self, didFailWithError: URLError(code)) }
}

@Suite struct UserPictureTests {
    private let server = PretendServer()
    private let provider = Provider()
    private let time = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_900_000_000))
    private let phone: Phone

    init() throws {
        phone = try Phone(server, key: "k1")
        provider.has(image(300, 300))
        points(to: provider.address)
    }

    private var account: Account { phone.connection.account }
    private var folder: URL { phone.folder.appending(path: "users/\(account.id)/picture") }
    private var files: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }

    private func points(to address: String?, user: String = "mira") { server.change { $0.pictures[user] = address } }
    private func later(_ seconds: TimeInterval) { time.withLock { $0 += seconds } }

    private func store(_ connection: ServerConnection? = nil, mostBytes: Int = UserPictureStore.mostBytes) -> UserPictureStore {
        let connection = connection ?? phone.connection
        let configuration = UserPictureStore.configuration
        configuration.protocolClasses = [PretendProtocol.self]
        // A busy Mac can take longer than the real ones, and then nothing would have come.
        (configuration.timeoutIntervalForRequest, configuration.timeoutIntervalForResource) = (3600, 3600)
        return UserPictureStore(folder: phone.folder.appending(path: "users/\(connection.account.id)/picture"), server: connection,
                                now: { [time] in time.withLock { $0 } }, configuration: configuration, mostBytes: mostBytes)
    }

    /// A store with a copy of a red picture.
    private func looked(headers: [String: String] = [:]) async -> (UserPictureStore, Data) {
        provider.has(image(300, 300), headers: headers)
        let store = store()
        guard case .changed(let copy?) = await store.look(.opened) else {
            Issue.record("No picture came")
            return (store, Data())
        }
        return (store, copy)
    }

    @Test func loadsAndKeepsASmallCopy() async throws {
        let (store, copy) = await looked()
        #expect(decoded(copy)?.width == 192 && decoded(copy)?.height == 192)
        #expect(decoded(copy)?.colorSpace?.name == CGColorSpace.sRGB)
        #expect(isAbout(colour(copy, 0.5, 0.5), red))
        #expect(store.saved() == copy && self.store().saved() == copy)
        #expect(files == ["picture.plist"])
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(try Data(contentsOf: folder.appending(path: "picture.plist")).starts(with: Data("bplist".utf8)))
    }

    @Test func theKeyGoesToTheServerAndNeverToTheProvider() async throws {
        _ = await looked()
        #expect(server.change { $0.requests }.filter { $0.path == "/me" }.map(\.user) == ["mira"])
        let asked = try #require(provider.asked.first)
        #expect(provider.asked.count == 1 && asked.httpMethod == "GET" && asked.url?.absoluteString == provider.address)
        for header in ["Authorization", "Cookie", "Proxy-Authorization"] { #expect(asked.value(forHTTPHeaderField: header) == nil) }
        #expect(!(asked.allHTTPHeaderFields ?? [:]).values.contains { $0.contains("k1") })
    }

    @Test func theConfigurationKeepsNothing() {
        let configuration = UserPictureStore.configuration
        #expect(configuration.urlCache == nil && configuration.httpCookieStorage == nil && configuration.urlCredentialStorage == nil)
        #expect(!configuration.httpShouldSetCookies)
        #expect(configuration.timeoutIntervalForRequest == 20 && configuration.timeoutIntervalForResource == 60)
    }

    @Test func theAddressStaysOutOfTheAccountAndOfWhatIsReturned() async throws {
        let answer = await store().look(.opened)
        #expect(!String(describing: answer).contains(provider.host))
        #expect(try !String(decoding: Data(contentsOf: phone.folder.appending(path: "account.json")), as: UTF8.self).contains(provider.host))
        #expect(URLCache.shared.cachedResponse(for: URLRequest(url: URL(string: provider.address)!)) == nil)
    }

    @Test(arguments: [(UserPictureStore.Reason.opened, 86_400.0), (.settings, 900.0)])
    func isLoadedAgainWhenItIsOld(reason: UserPictureStore.Reason, limit: TimeInterval) async {
        let (store, _) = await looked()
        later(limit - 1)
        #expect(await store.look(reason) == .same && provider.asked.count == 1)
        later(2)
        #expect(await store.look(reason) == .same && provider.asked.count == 2)
        // The time of this look counts from now on, also after a restart.
        #expect(await self.store().look(reason) == .same && provider.asked.count == 2)
    }

    @Test func aTimeInTheFutureCountsAsLongAgo() async {
        let (store, _) = await looked()
        later(-60)
        _ = await store.look(.opened)
        #expect(provider.asked.count == 2)
    }

    @Test func anotherAddressIsLoadedAtOnce() async {
        let (store, _) = await looked()
        provider.gives(Reply(body: image(300, 300, blue)), at: "/new.png")
        points(to: "https://\(provider.host)/new.png")
        guard case .changed(let copy?) = await store.look(.opened) else { return #expect(Bool(false)) }
        #expect(isAbout(colour(copy, 0.5, 0.5), blue) && store.saved() == copy)
    }

    @Test func theSameBytesKeepTheCopy() async {
        let (store, copy) = await looked()
        later(90_000)
        #expect(await store.look(.opened) == .same)
        #expect(store.saved() == copy && provider.asked.count == 2)
        provider.has(image(300, 300, blue))
        later(90_000)
        guard case .changed(let new?) = await store.look(.opened) else { return #expect(Bool(false)) }
        #expect(new != copy && store.saved() == new)
    }

    @Test(arguments: [("ETag", "If-None-Match", "\"one\""), ("Last-Modified", "If-Modified-Since", "Tue, 01 Jan 2030 00:00:00 GMT")])
    func nothingNewKeepsTheCopy(given: String, sent: String, value: String) async {
        let (store, copy) = await looked(headers: [given: value])
        #expect(provider.asked[0].value(forHTTPHeaderField: sent) == nil)
        provider.gives(Reply(status: 304))
        for _ in 0..<2 {
            later(90_000)
            #expect(await store.look(.opened) == .same)
            #expect(provider.asked.last?.value(forHTTPHeaderField: sent) == value)
        }
        _ = await store.look(.settings)
        #expect(provider.asked.count == 3 && store.saved() == copy)
        // Not with another address.
        points(to: "https://\(provider.host)/new.png")
        _ = await store.look(.opened)
        #expect(provider.asked.last?.value(forHTTPHeaderField: sent) == nil)
    }

    @Test(arguments: [Reply(error: .notConnectedToInternet), Reply(error: .timedOut), Reply(error: .networkConnectionLost), Reply(status: 408),
                      Reply(status: 429), Reply(status: 500), Reply(status: 503)])
    fileprivate func troubleKeepsTheCopyAndTriesAgain(reply: Reply) async {
        let (store, copy) = await looked()
        provider.gives(reply)
        later(90_000)
        #expect(await store.look(.opened) == .same && store.saved() == copy)
        // The time wasn't remembered.
        #expect(await store.look(.opened) == .same && provider.asked.count == 3)
        // A new address: the old copy stays until the new one has come.
        provider.gives(reply, at: "/new.png")
        points(to: "https://\(provider.host)/new.png")
        #expect(await store.look(.opened) == .same && store.saved() == copy)
        provider.gives(Reply(body: image(300, 300, blue)), at: "/new.png")
        #expect(await store.look(.opened) != .same && store.saved() != copy)
    }

    @Test(arguments: [Reply(status: 404), Reply(status: 410), Reply(status: 401), Reply(status: 403), Reply(status: 204), Reply(status: 304),
                      Reply(headers: ["Content-Type": "text/html"], body: Data("<html>Sign in</html>".utf8)), Reply(body: Data())])
    fileprivate func noPictureThereRemovesTheCopyForADay(reply: Reply) async {
        let (store, _) = await looked()
        provider.gives(reply)
        later(90_000)
        #expect(await store.look(.opened) == .changed(nil) && store.saved() == nil)
        later(86_000)
        #expect(await store.look(.settings) == .same && provider.asked.count == 2)
        later(500)
        #expect(await store.look(.settings) == .same && provider.asked.count == 3)
        provider.has(image(300, 300))
        later(90_000)
        #expect(await store.look(.opened) != .same && store.saved() != nil)
    }

    @Test func meWithoutAPictureRemovesTheCopy() async {
        // Never had one, or an older server.
        points(to: nil)
        #expect(await store().look(.opened) == .same && files.isEmpty)
        points(to: provider.address)
        let (store, _) = await looked()
        points(to: nil)
        #expect(await store.look(.opened) == .changed(nil))
        #expect(store.saved() == nil && files.isEmpty)
        #expect(await store.look(.opened) == .same)
    }

    @Test func alsoWhatIsRememberedAboutNoPictureGoes() async {
        provider.gives(Reply(status: 404))
        let store = store()
        #expect(await store.look(.opened) == .same && !files.isEmpty)
        points(to: nil)
        #expect(await store.look(.opened) == .changed(nil) && files.isEmpty)
    }

    @Test(arguments: ["http://HOST/picture.png", "https://mira:secret@HOST/picture.png", "https://mira@HOST/picture.png", "picture.png", "https://",
                      "file:///etc/hosts", ""])
    func anAddressThatIsNotAllowedIsAsIfMissing(address: String) async {
        let (store, _) = await looked()
        points(to: address.replacingOccurrences(of: "HOST", with: provider.host))
        #expect(await store.look(.opened) == .changed(nil) && files.isEmpty)
        #expect(provider.asked.count == 1)
    }

    @Test(arguments: [PretendServer.Trouble.noAnswer, .status(500, nil), .status(503, "unavailable"), .status(401, "not_signed_in"), .status(403, "no"),
                      .status(404, "not_found"), .answer(200, "<html>"), .answer(200, "{}"),
                      .answer(200, #"{"id": "theo", "picture": "https://elsewhere.example.org/theo.png"}"#), .answer(200, #"{"id": "theo"}"#)])
    fileprivate func nothingChangesWhenTheServerDoesNotSay(trouble: PretendServer.Trouble) async {
        let (store, copy) = await looked()
        server.change { $0.trouble = [trouble] }
        later(90_000)
        #expect(await store.look(.opened) == .same && store.saved() == copy)
        #expect(provider.asked.count == 1)
    }

    @Test func aRedirectIsFollowedWithoutSecrets() async {
        let other = Provider()
        other.has(image(300, 300, blue))
        provider.gives(Reply(status: 302, headers: ["Location": other.address]))
        guard case .changed(let copy?) = await store().look(.opened) else { return #expect(Bool(false)) }
        #expect(isAbout(colour(copy, 0.5, 0.5), blue) && other.asked.count == 1)
        for header in ["Authorization", "Cookie", "Proxy-Authorization"] { #expect(other.asked.first?.value(forHTTPHeaderField: header) == nil) }
    }

    @Test(arguments: ["http://HOST/picture.png", "https://mira:secret@HOST/picture.png"])
    func aRedirectElsewhereIsNotFollowed(location: String) async {
        let (store, _) = await looked()
        let other = Provider()
        other.has(image(300, 300, blue))
        provider.gives(Reply(status: 302, headers: ["Location": location.replacingOccurrences(of: "HOST", with: other.host)]))
        later(90_000)
        #expect(await store.look(.opened) == .changed(nil))
        #expect(other.asked.isEmpty)
    }

    @Test(arguments: [true, false]) func stopsWhenThereIsTooMuch(saysHowMuch: Bool) async {
        #expect(UserPictureStore.mostBytes == 10 * 1_048_576)
        _ = await looked()
        // It never ends, so only stopping early gives an answer.
        provider.gives(Reply(headers: saysHowMuch ? ["Content-Length": "100001"] : [:], body: Data(count: saysHowMuch ? 1000 : 100_001), endless: true))
        later(90_000)
        let store = store(mostBytes: 100_000)
        #expect(await store.look(.opened) == .changed(nil) && store.saved() == nil)
    }

    @Test func tooManyPixelsAreNotAPicture() async {
        // The same kind of file within the limit is one.
        provider.has(hugePNG(8000, 8000))
        let store = store()
        #expect(await store.look(.opened) != .same && store.saved() != nil)
        provider.has(hugePNG(12000, 12000))
        later(90_000)
        #expect(await store.look(.opened) == .changed(nil))
    }

    @Test(arguments: [(600, 200), (200, 600)]) func theMiddleIsCutOut(width: Int, height: Int) async throws {
        let wide = width > height
        provider.has(image(width, height, red, parts: [(CGRect(x: wide ? 200 : 0, y: wide ? 0 : 200, width: 200, height: 200), green),
                                                       (CGRect(x: wide ? 400 : 0, y: wide ? 0 : 400, width: 200, height: 200), blue)]))
        let store = store()
        _ = await store.look(.opened)
        let copy = try #require(store.saved())
        #expect(decoded(copy)?.width == 192 && decoded(copy)?.height == 192)
        for place in [(0.02, 0.02), (0.98, 0.98), (0.02, 0.98), (0.98, 0.02)] { #expect(isAbout(colour(copy, place.0, place.1), green)) }
    }

    @Test(arguments: [(1, 1, 1), (40, 30, 30), (5000, 3, 3)]) func aTinyOneIsNotMadeLarger(width: Int, height: Int, side: Int) async {
        provider.has(image(width, height))
        let store = store()
        _ = await store.look(.opened)
        #expect(store.saved().flatMap(decoded)?.width == side && store.saved().flatMap(decoded)?.height == side)
    }

    @Test func itIsTurnedTheRightWayUp() async throws {
        // The left half is what is at the top once it is turned.
        provider.has(image(400, 300, blue, parts: [(CGRect(x: 0, y: 0, width: 200, height: 300), red)], .jpeg, orientation: 6))
        let store = store()
        _ = await store.look(.opened)
        let copy = try #require(store.saved())
        #expect(isAbout(colour(copy, 0.5, 0.1), red) && isAbout(colour(copy, 0.5, 0.9), blue))
        #expect(isAbout(colour(copy, 0.1, 0.1), red))
    }

    @Test func theFirstFrameOfAnAnimatedOne() async throws {
        let frames = [red, blue].map { decoded(image(50, 50, $0))! }
        provider.has(encoded(frames, .gif))
        let store = store()
        _ = await store.look(.opened)
        let copy = try #require(store.saved())
        #expect(isAbout(colour(copy, 0.5, 0.5), red))
    }

    @Test func allTransparentIsNotAPicture() async {
        let context = CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        provider.has(encoded([context.makeImage()!], .png))
        let store = store()
        #expect(await store.look(.opened) == .same && store.saved() == nil)
    }

    @Test func aFileThatCannotBeReadIsNoPicture() async throws {
        let (store, copy) = await looked()
        try Data("broken".utf8).write(to: folder.appending(path: "picture.plist"))
        #expect(store.saved() == nil)
        #expect(await store.look(.opened) == .changed(copy))
    }

    @Test func isStillShownWhenItCannotBeSaved() async throws {
        // Where the folder should be there is a file.
        try Data().write(to: folder)
        let store = store()
        guard case .changed(.some) = await store.look(.opened) else { return #expect(Bool(false)) }
        #expect(store.saved() == nil)
    }

    @Test func twoAtOnceLoadOnce() async {
        provider.gives(Reply(body: image(300, 300), delay: 0.05))
        let store = store()
        async let a = store.look(.opened)
        async let b = store.look(.settings)
        let answers = await [a, b]
        #expect(provider.asked.count == 1 && answers.filter { $0 == .same }.count == 1)
    }

    @Test func signingOutRemovesTheCopyAndTheNextUserHasNone() async throws {
        let store = store()
        _ = await store.look(.opened)
        #expect(phone.store.picture(of: phone.connection).saved() != nil)
        await store.stop()
        phone.portfolio.close()
        try phone.store.signOut(phone.connection)
        #expect(await store.look(.settings) == .same)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        server.change { $0.keys["t1"] = "theo" }
        let next = try phone.store.signIn(ServerSession(key: "t1", user: ServerUser(id: "theo", username: "theo")), to: server.address)
        #expect(phone.store.picture(of: phone.store.connection(for: next)).saved() == nil)
    }

    @Test func stoppingDuringASlowLoadReturnsAtOnceAndLeavesNoFile() async throws {
        provider.gives(Reply(body: image(300, 300), delay: 10))
        let store = store()
        let look = Task { await store.look(.opened) }
        try await until { !provider.asked.isEmpty }
        await store.stop()
        // No clock is involved: the answer is still 10 seconds away, so none delivered says that stop() returned at once.
        #expect(provider.answered.isEmpty)
        #expect(await look.value == .same && files.isEmpty)
        #expect(await store.look(.opened) == .same && provider.asked.count == 1)
    }

    @Test func stoppingWhileTheBodyComesLeavesNoFile() async throws {
        provider.gives(Reply(body: image(300, 300), endless: true))
        let store = store()
        let look = Task { await store.look(.opened) }
        try await until { !provider.asked.isEmpty }
        try await Task.sleep(for: .milliseconds(20))
        await store.stop()
        #expect(await look.value == .same && files.isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func stoppingWhileTheServerIsAskedLeavesNoFile() async throws {
        server.change { $0.trouble = [.held] }
        let store = store()
        let look = Task { await store.look(.opened) }
        try await until { server.paths.contains("/me") }
        await store.stop()
        #expect(await look.value == .same && files.isEmpty && provider.asked.isEmpty)
    }
}
