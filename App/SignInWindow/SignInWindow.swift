import AuthenticationServices

/// The system's sign-in window, in a framework of its own that the app loads when somebody signs in: `AuthenticationServices` takes 0.1 s to
/// load, which every start of the app would otherwise wait for.
@objc(KortopiaSignInWindow)
final class SignInWindow: NSObject, SignInWindowOpener, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var anchor: UIWindow?

    func open(_ url: URL, scheme: String, over window: UIWindow, done: @escaping (URL?, Bool) -> Void) {
        anchor = window
        let session = ASWebAuthenticationSession(url: url, callback: .customScheme(scheme)) { [weak self] landed, error in
            let cancelled = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
            // Not promised to be on the main thread.
            Task { @MainActor in
                self?.session = nil
                done(landed, cancelled)
            }
        }
        // Private: the window remembers nobody, so that on a shared iPad the next one isn't signed in as the one before.
        session.prefersEphemeralWebBrowserSession = true
        session.presentationContextProvider = self
        self.session = session
        if !session.start() {
            self.session = nil
            done(nil, false)
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { anchor! }
}
