import KortopiaKit
import UIKit

/// Loads the framework with the sign-in window the first time it is needed.
enum SignInWindowLoader {
    static func open(_ url: URL) async throws -> URL {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let folder = Bundle.main.privateFrameworksURL, let framework = Bundle(url: folder.appending(path: "SignInWindow.framework")),
              framework.load(), let made = framework.classNamed("KortopiaSignInWindow") as? NSObject.Type,
              let opener = made.init() as? any SignInWindowOpener, let window = scenes.compactMap(\.keyWindow).first else { throw SignInError.failed }
        return try await withCheckedThrowingContinuation { result in
            opener.open(url, scheme: SignIn.callbackScheme, over: window) { landed, cancelled in
                // Holds on to it for as long as the window is open.
                withExtendedLifetime(opener) {
                    if let landed { result.resume(returning: landed) } else { result.resume(throwing: cancelled ? SignInError.cancelled : .failed) }
                }
            }
        }
    }
}
