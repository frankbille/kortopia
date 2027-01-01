import CardScanner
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
    let picture: UserPicture
    let results: ScanResults
    /// Set while the user signs in again after the session has ended.
    var again: SignInModel?
    /// Nil with the sample data, which has no server.
    @ObservationIgnored let connection: ServerConnection?
    @ObservationIgnored private let accounts: AccountStore?
    @ObservationIgnored private let engine: SyncEngine?
    @ObservationIgnored private let catalog: Catalog
    @ObservationIgnored private let store: FingerprintStore?
    @ObservationIgnored private let known: KnownCards
    /// The scanner has loaded its cards. Nothing else is begun before that.
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var active = false
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var charging: Task<Void, Never>?

    init(account: Account, accounts: AccountStore) {
        let log = ScanLog(directory: URL.documentsDirectory.appending(path: "scans"))
        let start = ScannerStart(log: log)
        let connection = accounts.connection(for: account)
        let folder = accounts.catalogFolder(of: account.server)
        // Without room on the phone all of it still works, and is fetched again next time.
        let catalog = (try? Catalog(folder: folder)) ?? .inMemory()
        let store = try? FingerprintStore(folder: folder, method: CardRecognizer.method)
        start.load(catalog, store)
        let known = KnownCards(catalog: catalog, store: store) { [pipeline = start.pipeline] in pipeline.use($0, isWhole: $1) }
        let portfolio = Portfolio(catalog: catalog) { try accounts.portfolio(of: account) }
        let history = ValueHistory(database: portfolio.database, catalog: catalog)
        let currency = CurrencyModel(catalog: catalog, defaults: .standard)
        portfolio.rates = { currency.rates }
        let cardList = CardList(catalog: catalog)
        let images = CardImages(catalog: catalog, store: CardImageStore(folder: folder.appending(path: "pictures"), server: connection))
        let engine = SyncEngine(server: connection, portfolio: portfolio.database, catalog: catalog, fingerprints: store, came: { _ in await known.came() }) { data in
            switch data {
            case .portfolio, .gradedPrices: await portfolio.reload()
            case .values: await history.reload()
            case .prices: await portfolio.prices.reload()
            case .cards:
                await cardList.changed()
                await images.changed()
                await known.changed()
            case .fingerprints: await known.changed()
            case .rates: await currency.reload()
            }
        }
        (self.account, self.accounts, self.connection, self.catalog, self.store, self.engine) = (account, accounts, connection, catalog, store, engine)
        (self.portfolio, self.history, self.cardList, self.images) = (portfolio, history, cardList, images)
        self.currency = currency
        picture = UserPicture(store: accounts.picture(of: connection))
        results = ScanResults(folder: accounts.scansFolder(of: account), log: log, server: connection)
        settings = Self.settings(images, catalog, scans: log.directory)
        sync = SyncModel(portfolio: portfolio, defaults: .standard) { try await engine.sync($0) }
        known.trouble = { [sync] in
            sync.signedOut ? String(localized: "You have been signed out. The cards come when you have signed in again.") : sync.trouble?.text
        }
        sync.behind = { history.isBehind(portfolio.prices.day) }
        scanner = Scanner(portfolio: portfolio, known: known, start: start)
        self.known = known
        scanner.rests = { [weak self] in self?.scannerRests() }
        charging = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIDevice.batteryStateDidChangeNotification) {
                if self?.scanner.resting == true { self?.scannerRests() }
            }
        }
        sync.reachable = { [weak self] in
            images.retry()
            self?.lookAtPicture()
        }
        scanner.begin { [weak self] in self?.scannerIsReady() }
    }

    /// The sample data.
    init(account: Account, portfolio: Portfolio, catalog: Catalog, images: CardImages, sync: SyncModel, known: KnownCards, scans: URL?,
         picture: UserPicture, results: ScanResults) {
        (self.picture, self.results, self.known) = (picture, results, known)
        settings = Self.settings(images, catalog, scans: scans)
        (self.account, self.portfolio, self.catalog, self.images, self.sync) = (account, portfolio, catalog, images, sync)
        (accounts, connection, engine, store) = (nil, nil, nil, nil)
        cardList = CardList(catalog: catalog)
        let currency = CurrencyModel(catalog: catalog, defaults: .standard)
        portfolio.rates = { currency.rates }
        self.currency = currency
        history = ValueHistory(database: portfolio.database, catalog: catalog)
        scanner = Scanner(portfolio: portfolio, known: known, start: ScannerStart())
        scanner.begin { [weak self] in self?.scannerIsReady() }
    }

    private static func settings(_ images: CardImages, _ catalog: Catalog, scans: URL?) -> SettingsModel {
        SettingsModel(pictures: images.store, scans: scans, catalog: catalog) { images.forget() }
    }

    private func scannerIsReady() {
        ready = true
        guard !closed else { return }
        if active { opened() }
        #if DEBUG
        if let seen = DebugLaunch.seen, let store {
            DebugSeen.run(seen, index: { [catalog] in try? KnownCards.index(store, catalog) }, into: scanner.pipeline)
        }
        #endif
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
        if ready { opened() }
    }

    /// Only once the scanner is ready.
    private func opened() {
        sync.opened()
        lookAtPicture()
        results.opened()
    }

    /// The camera has stopped. What came of the scans is sent then, and the scanner is tested on them while the phone is charging.
    private func scannerRests() {
        guard connection != nil, active, !closed else { return }
        Task(priority: .utility) {
            // When the app is left, what the portfolio has to send goes first: see `enteredBackground`.
            guard active else { return }
            await results.send()
            guard results.isOn else { return }
            let device = UIDevice.current, pipeline = scanner.pipeline
            device.isBatteryMonitoringEnabled = true
            await results.replay(with: known.isComplete ? pipeline.data() : nil, while: { [self] in
                active && !closed && scanner.resting && [.charging, .full].contains(device.batteryState)
                    && ProcessInfo.processInfo.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
            }) { await pipeline.replay($0, source: .current) }
        }
    }

    private func lookAtPicture() {
        if ready, !closed { picture.look(.opened) }
    }

    /// Changes that wait are sent before the phone puts the app to sleep.
    func enteredBackground() {
        active = false
        let application = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        func end() {
            guard task != .invalid else { return }
            application.endBackgroundTask(task)
            task = .invalid
        }
        task = application.beginBackgroundTask { MainActor.assumeIsolated { end() } }
        Task {
            await sync.closed()
            await results.send()
            // The first cards go on coming for as long as the phone allows, and the rest when the app is opened again.
            while sync.running, task != .invalid { try? await Task.sleep(for: .seconds(0.5)) }
            end()
        }
    }

    /// The session has ended, and the same user signs in again.
    func signInAgain() {
        again = SignInModel(again: account, device: UIDevice.current.name) { [weak self] session, _ in
            guard let self, let accounts, let connection else { return }
            account = try await accounts.signInAgain(session, as: connection)
            sync.signedInAgain()
            lookAtPicture()
        }
    }

    /// Before the user is signed out: nothing is sent, scanned or saved any more.
    func close() async {
        closed = true
        results.stop()
        charging?.cancel()
        sync.stop()
        scanner.end()
        await engine?.stop()
        await picture.close()
        portfolio.database?.close()
        catalog.close()
        store?.close()
    }
}
