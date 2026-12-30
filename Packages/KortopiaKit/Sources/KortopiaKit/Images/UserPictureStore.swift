import Foundation

/// The user's own profile picture: a small copy on the phone of what the provider they sign in with has.
public actor UserPictureStore {
    public enum Reason: Sendable { case opened, settings }

    public enum Answer: Equatable, Sendable {
        case same
        /// The copy to show from now on. Nil: there is none any more.
        case changed(Data?)
    }

    init(folder: URL, server: ServerConnection) {}

    /// The copy on the phone, for the first render.
    public nonisolated func saved() -> Data? { nil }

    /// Asks the server where the picture is, and loads it when it is time to.
    public func look(_ reason: Reason) async -> Answer { .same }

    /// For good, before the user is signed out. When it returns nothing is written any more.
    public func stop() async {}
}
