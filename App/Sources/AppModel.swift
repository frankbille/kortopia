import CardScanner
import Foundation
import KortopiaKit

/// What lives as long as the app.
final class AppModel {
    let portfolio: Portfolio
    let images: CardImages
    let scanner: Scanner
    let cardList = CardList()

    init() {
        let sample = DebugLaunch.preview
        let support = URL.applicationSupportDirectory
        portfolio = Portfolio(source: sample ? NoNetwork() : TCGdexPriceSource()) {
            switch DebugLaunch.screen {
            case "portfolio-empty": try .inMemory()
            case "database-error": throw PortfolioError.damaged
            default: try sample ? SampleData.database() : PortfolioDatabase(url: support.appending(path: "Kortopia/portfolio.sqlite"))
            }
        }
        images = CardImages(directory: support.appending(path: "CardImages"), offline: sample)
        let log = sample ? nil : ScanLog(directory: URL.documentsDirectory.appending(path: "scans"))
        scanner = Scanner(portfolio: portfolio, log: log, cardList: cardList)
        DebugScreens.prepare(portfolio: portfolio, scanner: scanner)
        scanner.begin()
    }
}

/// For the sample data, which needs no network.
private struct NoNetwork: PriceSource {
    func prices(for cardID: String) async throws -> [VersionPrice] { throw URLError(.notConnectedToInternet) }
}
