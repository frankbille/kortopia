import UIKit

/// What the app knows of the framework `SignInWindow`, which has this file too.
@objc(KortopiaSignInWindowOpener)
protocol SignInWindowOpener: NSObjectProtocol {
    /// - Parameter done: the address the window ended at. Without one, whether the user closed it.
    func open(_ url: URL, scheme: String, over window: UIWindow, done: @escaping (URL?, Bool) -> Void)
}
