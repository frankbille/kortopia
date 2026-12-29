import CardScanner
import KortopiaKit
import SwiftUI

struct FoundPanel: View {
    let model: ScanModel
    let result: ScanResult

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                picture
                VStack(alignment: .leading, spacing: 2) {
                    title
                    Text(verbatim: "\(result.card.setName) · \(result.card.displayNumber)")
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                    note
                    Spacer(minLength: 0)
                    VersionChips(versions: result.card.versions, version: result.version, prices: result.prices,
                                 added: Set(result.added.keys)) { model.select(version: $0) }
                }
            }
            AddControls(added: result.addedCount, available: model.portfolio.available, card: result.card.name,
                        add: { model.add() }, undo: { model.undo() })
        }
        .padding(14)
    }

    /// Opens the larger view.
    private var picture: some View {
        Button { model.previewFound() } label: {
            CardImageView(result.card).frame(width: 93)
                .overlay(alignment: .bottomTrailing) {
                    // Readable on any artwork.
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(.black.opacity(0.65), in: .circle)
                        .overlay(Circle().strokeBorder(.white.opacity(0.35)))
                        .padding(4)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: result.card.name))
        .accessibilityHint(Text("Shows a larger picture"))
    }

    private var title: some View {
        HStack(spacing: 4) {
            Text(result.card.name).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.5)
            Spacer(minLength: 0)
            Menu {
                Button("Wrong card", systemImage: "xmark.circle", role: .destructive) { model.reject() }
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3).frame(width: 36, height: 28).contentShape(.rect)
            }
            .accessibilityLabel(Text("More"))
            KeepScanningButton { model.discard() }
        }
    }

    @ViewBuilder private var note: some View {
        if result.numberOnly {
            NumberOnlyWarning().lineLimit(2).minimumScaleFactor(0.8)
        } else {
            if let owned = result.ownership.text { Text(verbatim: owned).font(.footnote.weight(.semibold)) }
            if let both = PriceText.uncertain(result.prices?.prices.first { $0.version == result.version }) {
                Text("Uncertain price: \(both.cardmarket) or \(both.tcgplayer)")
                    .font(.caption).foregroundStyle(.orange).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }
}

/// Next to a card that was recognised by its number only.
struct NumberOnlyWarning: View {
    var body: some View {
        Label("Check the number: this card has no picture to compare", systemImage: "exclamationmark.triangle.fill")
            .font(.caption).foregroundStyle(.orange)
    }
}

/// What the Add button says when there is nowhere to add to.
struct PortfolioUnavailableLabel: View {
    var body: some View { Label("Portfolio can't be opened", systemImage: "exclamationmark.triangle") }
}

/// The card's versions, each with its price.
struct VersionChips: View {
    let versions: [String]
    let version: String
    let prices: CardPrices?
    var height: CGFloat = 46
    /// The versions that have copies added from this result.
    var added: Set<String> = []
    let select: (String) -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let names = VersionName.names(versions)
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    if versions.isEmpty {
                        Text(verbatim: PriceText.text(prices, version: "")).font(.headline)
                    }
                    ForEach(versions, id: \.self) { version in
                        chip(version, name: names[version] ?? version).id(version)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .onChange(of: version, initial: true) { scroll.scrollTo(version) }
        }
        .frame(height: height)
    }

    private func chip(_ chip: String, name: String) -> some View {
        let selected = chip == version
        return Button { select(chip) } label: {
            VStack(spacing: 1) {
                HStack(spacing: 3) {
                    if added.contains(chip) { Image(systemName: "checkmark").font(.caption2.bold()).accessibilityHidden(true) }
                    Text(verbatim: name).font(.caption)
                }
                Text(verbatim: PriceText.text(prices, version: chip)).font(.subheadline.bold()).monospacedDigit()
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 12)
            .frame(height: height)
            // The tint is light on a dark screen and dark on a light one.
            .foregroundStyle(selected ? AnyShapeStyle(colorScheme == .dark ? .black : .white) : AnyShapeStyle(.primary))
            .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(added.contains(chip) ? Text("Added") : Text(verbatim: ""))
    }
}
