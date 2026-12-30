import CoreGraphics
import Foundation
import ImageIO
import KortopiaKit
import Observation

/// The user's own profile picture as the screens show it. Without one they show the first letter of the username.
@Observable
final class UserPicture {
    /// What has come since the app was opened.
    private var new: CGImage??
    /// Read when it is first shown, so that the start doesn't wait for it and no letter is seen before it.
    @ObservationIgnored private lazy var saved = store?.saved().flatMap(Self.image)
    @ObservationIgnored private let store: UserPictureStore?
    @ObservationIgnored private var running = false
    /// The settings were opened while it was asked.
    @ObservationIgnored private var again = false

    init(store: UserPictureStore?) { self.store = store }

    /// For previews.
    init(image: CGImage?) {
        store = nil
        new = .some(image)
    }

    var image: CGImage? { new ?? saved }

    /// Nobody waits for it, and it goes on when the screen that asked is closed.
    func look(_ reason: UserPictureStore.Reason) {
        guard let store else { return }
        guard !running else {
            if reason == .settings { again = true }
            return
        }
        running = true
        Task(priority: .utility) {
            if case .changed(let data) = await store.look(reason) { new = .some(data.flatMap(Self.image)) }
            running = false
            if again {
                again = false
                look(.settings)
            }
        }
    }

    /// Before the user is signed out.
    func close() async { await store?.stop() }

    private nonisolated static func image(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }
}
