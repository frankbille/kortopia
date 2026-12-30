import Darwin
import Foundation

/// A file of fingerprints, one after the other, read and written by their place in it.
struct RowFile: ~Copyable {
    /// Writes all of the bytes there, or throws. Tests put one in that fails, as when the phone is full.
    typealias Write = @Sendable (_ file: Int32, _ bytes: Data, _ offset: off_t) throws -> Void

    private let file: Int32
    private let writer: Write

    init(_ url: URL, writer: @escaping Write) throws {
        file = open(url.path, O_RDWR | O_CREAT, 0o644)
        guard file >= 0 else { throw Self.failure() }
        self.writer = writer
    }

    deinit { close(file) }

    func write(_ rows: Data, at row: Int) throws { try writer(file, rows, off_t(row) * off_t(FingerprintStore.bytes)) }

    func read(_ row: Int) throws -> Data {
        var data = Data(count: FingerprintStore.bytes)
        let read = data.withUnsafeMutableBytes { pread(file, $0.baseAddress, $0.count, off_t(row) * off_t($0.count)) }
        guard read == FingerprintStore.bytes else { throw Self.failure() }
        return data
    }

    /// What was written reaches the disk before anything that is written after it, such as the database that counts on it.
    func sync() throws {
        if fcntl(file, F_BARRIERFSYNC) != 0, fsync(file) != 0 { throw Self.failure() }
    }

    static let pwriteAll: Write = { file, bytes, offset in
        try bytes.withUnsafeBytes { bytes in
            var done = 0
            while done < bytes.count {
                let written = pwrite(file, bytes.baseAddress! + done, bytes.count - done, offset + off_t(done))
                guard written > 0 else { throw failure() }
                done += written
            }
        }
    }

    private static func failure() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
