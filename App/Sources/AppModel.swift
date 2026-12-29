import Foundation
import KortopiaKit
import Observation
import UIKit

/// What lives as long as the app: who is signed in, and everything that is theirs.
@Observable
final class AppModel {
    /// Nil until somebody signs in. A new one for each user, so that nothing of one can be left with the next.
    private(set) var home: Home?
    private(set) var signIn: SignInModel?
    @ObservationIgnored private let accounts = AccountStore(folder: URL.applicationSupportDirectory.appending(path: "Kortopia"))
    /// The address used last, which stays when the user signs out.
    private static let server = "server"

    init() {
        if DebugLaunch.preview {
            signIn = DebugScreens.signIn()
            home = signIn == nil ? DebugScreens.home() : nil
        } else if let account = accounts.current() {
            let home = Home(account: account, accounts: accounts)
            DebugScreens.prepare(portfolio: home.portfolio, scanner: home.scanner)
            self.home = home
        } else {
            accounts.tidy()
            askToSignIn()
        }
    }

    private func askToSignIn() {
        let address = UserDefaults.standard.string(forKey: Self.server) ?? ""
        signIn = SignInModel(address: address, device: UIDevice.current.name) { [weak self, accounts] session, server in
            do {
                let account = try accounts.signIn(session, to: server)
                UserDefaults.standard.set(server.name, forKey: Self.server)
                self?.home = Home(account: account, accounts: accounts)
                self?.signIn = nil
            } catch {
                await accounts.end(session, on: server)
                throw error
            }
        }
    }

    /// Removes what is the user's from the phone. What hasn't been sent is lost, which they have been told.
    func signOut() async {
        guard let home, let connection = home.connection else { return }
        await home.close()
        do {
            try accounts.signOut(connection)
            self.home = nil
            askToSignIn()
        } catch {
            // Nothing was removed, so they are still signed in.
            self.home = Home(account: home.account, accounts: accounts)
        }
    }
}
