import CardScanner
import KortopiaKit
import SwiftUI

struct FoundPanel: View {
    let model: ScanModel
    let result: ScanResult
    @State private var adds = 0

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                CardImageView(result.card).frame(width: 93)
                VStack(alignment: .leading, spacing: 2) {
                    title
                    Text(verbatim: "\(result.card.setName) · \(result.card.displayNumber)")
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                    note
                    Spacer(minLength: 0)
                    VersionChips(versions: result.card.versions, version: result.version, prices: result.prices) { model.select(version: $0) }
                }
            }
            buttons
        }
        .padding(14)
        .sensoryFeedback(.impact, trigger: adds)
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
            Label("Check the number: this card has no picture to compare", systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange).lineLimit(2).minimumScaleFactor(0.8)
        } else {
            if result.ownedCount > 0 { Text("You have \(result.ownedCount)").font(.footnote.weight(.semibold)) }
            if let both = PriceText.uncertain(result.prices?.prices.first { $0.version == result.version }) {
                Text("Uncertain price: \(both.cardmarket) or \(both.tcgplayer)")
                    .font(.caption).foregroundStyle(.orange).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            Button {
                if model.add() { adds += 1 }
            } label: {
                Group {
                    if !model.portfolio.available {
                        PortfolioUnavailableLabel()
                    } else if result.addedCount > 0 {
                        Label("Added (\(result.addedCount))", systemImage: "checkmark")
                    } else {
                        Label("Add", systemImage: "plus")
                    }
                }
                .font(.headline)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .foregroundStyle(model.portfolio.available ? AnyShapeStyle(.black) : AnyShapeStyle(.secondary))
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.portfolio.available)
            .accessibilityHint(result.addedCount > 0 ? Text("Adds one more") : Text(verbatim: ""))

            if result.addedCount > 0 {
                Button { model.undo() } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward").font(.headline)
                }
                .buttonStyle(.bordered)
            }
        }
        .controlSize(.large)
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
                Text(verbatim: name).font(.caption)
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
    }
}
