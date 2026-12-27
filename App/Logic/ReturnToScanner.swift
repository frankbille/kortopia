import Foundation

/// The app goes back to the Scan tab after it has been away for a while: what you want then is most likely to scan a card.
struct ReturnToScanner {
    static let after: TimeInterval = 5 * 60
    private var leftAt: Date?

    mutating func enteredBackground(at date: Date) { leftAt = date }

    /// Whether to go back to the scanner. Also false when the app was only inactive, as behind Control Center.
    mutating func becameActive(at date: Date) -> Bool {
        defer { leftAt = nil }
        guard let leftAt else { return false }
        return date.timeIntervalSince(leftAt) >= Self.after
    }
}
