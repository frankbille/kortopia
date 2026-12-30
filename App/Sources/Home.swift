import KortopiaKit
import Observation
import SwiftUI

/// Everything that is the signed-in user's: their portfolio, the scanner that adds to it, and the server it comes from.
@Observable
final class Home {
    private(set) var account: Account
    let portfolio: Portfolio
    let history: ValueHistory
    let images: CardImages
    let scanner: Scanner
    let cardList: CardList
    let sync: SyncModel
    let settings: SettingsModel
    let currency: CurrencyModel
    /// Set while the user signs in again after the session has ended.
    var again: SignInModel?
    /// Nil with the sample data, which has no server.
    @ObservationIgnored let connection: ServerConnection?
    @ObservationIgnored private let accounts: AccountStore?
    @ObservationIgnored private let engine: SyncEngine?
    @ObservationIgnored private let catalog: Catalog
    /// The scanner has loaded its cards. Nothing else is begun before that.
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var active = false
    @ObservationIgnored private var closed = false

    init(account: Account, accounts: AccountStore) {
        let log = ScanLog(directory: URL.documentsDirectory.appending(path: "scans"))
        let start = ScannerStart(log: log)
        let connection = accounts.connection(for: account)
        let folder = accounts.catalogFolder(of: account.server)
        // Without room on the phone all of it still works, and is fetched again next time.
        let catalog = (try? Catalog(folder: folder)) ?? .inMemory()
        let portfolio = Portfolio(catalog: catalog) { try accounts.portfolio(of: account) }
        let history = ValueHistory(database: portfolio.database)
        let currency = CurrencyModel(catalog: catalog, defaults: .standard)
        let cardList = CardList(catalog: catalog)
        let images = CardImages(catalog: catalog, store: CardImageStore(folder: folder.appending(path: "pictures"), server: connection))
        let engine = SyncEngine(server: connection, portfolio: portfolio.database, catalog: catalog) { data in
            switch data {
            case .portfolio: await portfolio.reload()
            case .values: await history.reload()
            case .prices: await portfolio.prices.reload()
            case .cards:
                await cardList.changed()
                await images.changed()
            case .fingerprints: break
            case .rates: await currency.reload()
            }
        }
        (self.account, self.accounts, self.connection, self.catalog, self.engine) = (account, accounts, connection, catalog, engine)
        (self.portfolio, self.history, self.cardList, self.images) = (portfolio, history, cardList, images)
        self.currency = currency
        settings = Self.settings(images, scans: log.directory)
        sync = SyncModel(portfolio: portfolio, defaults: .standard) { try await engine.sync($0) }
        sync.reachable = { images.retry() }
        sync.behind = { history.isBehind(portfolio.prices.day) }
        scanner = Scanner(portfolio: portfolio, start: start)
        scanner.begin { [weak self] in self?.scannerIsReady() }
    }

    /// The sample data.
    init(account: Account, portfolio: Portfolio, catalog: Catalog, images: CardImages, sync: SyncModel, scans: URL?) {
        settings = Self.settings(images, scans: scans)
        (self.account, self.portfolio, self.catalog, self.images, self.sync) = (account, portfolio, catalog, images, sync)
        (accounts, connection, engine) = (nil, nil, nil)
        cardList = CardList(catalog: catalog)
        currency = CurrencyModel(catalog: catalog, defaults: .standard)
        history = ValueHistory(database: portfolio.database)
        scanner = Scanner(portfolio: portfolio, start: ScannerStart())
        scanner.begin { [weak self] in self?.scannerIsReady() }
    }

    private static func settings(_ images: CardImages, scans: URL?) -> SettingsModel {
        SettingsModel(pictures: images.store, scans: scans, cardData: Bundle.main.resourceURL?.appending(path: "CardData")) { images.forget() }
    }

    private func scannerIsReady() {
        ready = true
        guard !closed else { return }
        if active { sync.opened() }
        // Ready for when the portfolio is opened.
        Task {
            scanner.model.trade.load()
            await portfolio.prices.prepare(portfolio.entries.map(\.card.id))
            await history.reload()
        }
        if let accounts { Task.detached(priority: .background) { accounts.tidy() } }
    }

    /// The app is what the user sees.
    func becameActive() {
        active = true
        history.look()
        if ready { sync.opened() }
    }

    /// Changes that wait are sent before the phone puts the app to sleep.
    func enteredBackground() {
        active = false
        let application = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        func end() {
            application.endBackgroundTask(task)
            task = .invalid
        }
        task = application.beginBackgroundTask { MainActor.assumeIsolated { end() } }
        Task {
            await sync.closed()
            end()
        }
    }

    /// The session has ended, and the same user signs in again.
    func signInAgain() {
        again = SignInModel(again: account, device: UIDevice.current.name) { [weak self] session, _ in
            guard let self, let accounts, let connection else { return }
            account = try await accounts.signInAgain(session, as: connection)
            sync.signedInAgain()
        }
    }

    /// Before the user is signed out: nothing is sent, scanned or saved any more.
    func close() async {
        closed = true
        sync.stop()
        scanner.end()
        await engine?.stop()
        portfolio.database?.close()
        catalog.close()
    }
}
