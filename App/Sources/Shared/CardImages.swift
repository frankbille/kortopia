import CardScanner
import KortopiaKit
import Observation
import SwiftUI

/// Card pictures: kept in memory, else read from the phone, else fetched from the server and kept.
@Observable
final class CardImages {
    @ObservationIgnored private let catalog: Catalog
    @ObservationIgnored let store: CardImageStore
    @ObservationIgnored private let cache = NSCache<NSString, UIImage>()
    /// Rises when a picture that couldn't be shown may be there now.
    private(set) var tries = 0

    init(catalog: Catalog, store: CardImageStore) { (self.catalog, self.store) = (catalog, store) }

    /// Other cards, or other pictures of them, have come from the server.
    func changed() {
        cache.removeAllObjects()
        tries += 1
    }

    /// The pictures on the phone have been deleted. What is on the screen stays, and isn't fetched again at once.
    func forget() { cache.removeAllObjects() }

    /// The server can be reached again.
    func retry() { tries += 1 }

    /// What can be shown at once.
    func now(_ cardID: String, _ size: CardImageSize) -> UIImage? {
        let key = "\(size.rawValue) \(cardID)" as NSString
        if let found = cache.object(forKey: key) { return found }
        guard let found = store.stored(cardID, size, version: version(cardID, size)).flatMap(UIImage.init(data:)) else { return nil }
        cache.setObject(found, forKey: key)
        return found
    }

    /// Nil: the server has no picture, or can't be reached.
    func load(_ cardID: String, _ size: CardImageSize) async -> UIImage? {
        guard let version = version(cardID, size), let data = try? await store.data(for: cardID, size, version: version),
              let loaded = UIImage(data: data) else { return now(cardID, size) }
        cache.setObject(loaded, forKey: "\(size.rawValue) \(cardID)" as NSString)
        return loaded
    }

    private func version(_ cardID: String, _ size: CardImageSize) -> String? {
        let pictures = catalog.pictures(cardID)
        return size == .small ? pictures?.small : pictures?.large
    }
}

/// A card picture, or a drawn stand-in with the name and number.
struct CardImageView: View {
    let cardID: String
    let name: String
    let number: String
    var size = CardImageSize.small
    /// The name and number drawn where there is no picture. False in a small chip, where they would only wrap.
    var standinText = true

    @Environment(CardImages.self) private var images
    @State private var loaded: (id: String, image: UIImage)?

    private struct Wanted: Hashable { let cardID: String, tries: Int }

    init(_ card: Card, size: CardImageSize = .small, standinText: Bool = true) {
        (cardID, name, number) = (card.id, card.name, card.displayNumber)
        (self.size, self.standinText) = (size, standinText)
    }

    init(_ card: SavedCard, size: CardImageSize = .small, standinText: Bool = true) {
        (cardID, name, number) = (card.id, card.name, card.number)
        (self.size, self.standinText) = (size, standinText)
    }

    var body: some View {
        let shown = (loaded?.id == cardID ? loaded?.image : nil) ?? images.now(cardID, size)
            ?? (size == .large ? images.now(cardID, .small) : nil)
        Color.clear
            .aspectRatio(CardGeometry.aspect, contentMode: .fit)
            .overlay {
                GeometryReader { geometry in
                    let shape = RoundedRectangle(cornerRadius: geometry.size.width * 0.048, style: .continuous)
                    if let shown {
                        Image(uiImage: shown).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipShape(shape)
                    } else {
                        VStack(spacing: 4) {
                            if standinText {
                                Text(name).font(.system(size: max(9, geometry.size.width * 0.11), weight: .semibold))
                                Text(number).font(.system(size: max(8, geometry.size.width * 0.09)))
                            }
                        }
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(4)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .background(.quaternary, in: shape)
                        .overlay(shape.strokeBorder(.tertiary))
                    }
                }
            }
            .accessibilityHidden(true)
            .task(id: Wanted(cardID: cardID, tries: images.tries)) {
                if let image = await images.load(cardID, size) { loaded = (cardID, image) }
            }
    }
}
