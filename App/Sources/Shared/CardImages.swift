import CardScanner
import KortopiaKit
import Observation
import SwiftUI

/// Card pictures: kept in memory, else read from the app or the disk, else downloaded.
@Observable
final class CardImages {
    @ObservationIgnored private let store: CardImageStore
    @ObservationIgnored private let cache = NSCache<NSString, UIImage>()
    @ObservationIgnored private let bundled = Bundle.main.resourceURL?.appending(path: "CardImages")

    init(directory: URL, offline: Bool) {
        store = offline
            ? CardImageStore(directory: directory, bundled: bundled) { _ in throw URLError(.notConnectedToInternet) }
            : CardImageStore(directory: directory, bundled: bundled)
    }

    /// What can be shown at once.
    func now(_ cardID: String, _ image: String?, _ size: CardImageSize) -> UIImage? {
        let key = "\(size.rawValue) \(cardID)" as NSString
        if let found = cache.object(forKey: key) { return found }
        var found = image.flatMap { store.stored($0, size: size) }.flatMap(UIImage.init(data:))
        // Some cards have a picture in the app but no address to download it from.
        if found == nil, size == .low, cardID.hasPrefix("en/"), let bundled {
            found = UIImage(contentsOfFile: bundled.appending(path: "\(cardID.dropFirst(3)).webp").path)
        }
        if let found { cache.setObject(found, forKey: key) }
        return found
    }

    func load(_ cardID: String, _ image: String?, _ size: CardImageSize) async -> UIImage? {
        if let found = now(cardID, image, size) { return found }
        guard let image, let data = try? await store.data(for: image, size: size), let loaded = UIImage(data: data) else { return nil }
        cache.setObject(loaded, forKey: "\(size.rawValue) \(cardID)" as NSString)
        return loaded
    }
}

/// A card picture, or a drawn stand-in with the name and number.
struct CardImageView: View {
    let cardID: String
    let image: String?
    let name: String
    let number: String
    var size = CardImageSize.low

    @Environment(CardImages.self) private var images
    @State private var loaded: (id: String, image: UIImage)?

    init(_ card: Card, size: CardImageSize = .low) {
        (cardID, image, name, number) = (card.id, card.image, card.name, card.displayNumber)
        self.size = size
    }

    init(_ card: SavedCard, size: CardImageSize = .low) {
        (cardID, image, name, number) = (card.id, card.image, card.name, card.number)
        self.size = size
    }

    var body: some View {
        let shown = (loaded?.id == cardID ? loaded?.image : nil) ?? images.now(cardID, image, size)
            ?? (size == .high ? images.now(cardID, image, .low) : nil)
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
                            Text(name).font(.system(size: max(9, geometry.size.width * 0.11), weight: .semibold))
                            Text(number).font(.system(size: max(8, geometry.size.width * 0.09)))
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
            .task(id: cardID) {
                if let image = await images.load(cardID, image, size) { loaded = (cardID, image) }
            }
    }
}
