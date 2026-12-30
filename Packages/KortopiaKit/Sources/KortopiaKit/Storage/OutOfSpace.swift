import Foundation
import GRDB

extension Error {
    /// The phone is full.
    public var isOutOfSpace: Bool {
        switch self {
        case let error as DatabaseError: error.resultCode == .SQLITE_FULL
        case let error as POSIXError: error.code == .ENOSPC || error.code == .EDQUOT
        case let error as CocoaError: error.code == .fileWriteOutOfSpace
        default: false
        }
    }
}
