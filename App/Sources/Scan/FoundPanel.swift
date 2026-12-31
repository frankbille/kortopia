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
                    Group {
                        if result.card.isEnglish {
                            Text(verbatim: "\(result.card.setName) · \(result.card.displayNumber)").lineLimit(1).minimumScaleFactor(0.75)
                        } else {
                            LanguageSetLine(card: SavedCard(result.card))
                        }
                    }
                    .font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        note
                        Spacer(minLength: 0)
                        // Not for a card the user chose by hand: no scan is behind it.
                        if !result.byHand { wrongCard }
                    }
                    Spacer(minLength: 0)
                    VersionChips(versions: result.card.versions, version: result.version, prices: result.prices,
                                 added: Set(result.added.keys)) { model.select(version: $0) }
                }
            }
            AddControls(added: result.addedCount, available: model.portfolio.available, card: result.card.spokenName,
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
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(result.card.spokenName))
        .accessibilityHint(Text("Shows a larger picture"))
    }

    private var title: some View {
        HStack(spacing: 4) {
            Text.name(of: result.card).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.5)
            Spacer(minLength: 0)
            KeepScanningButton { model.discard() }
        }
    }

    @ViewBuilder private var note: some View {
        if result.numberOnly {
            Label("Check the number: no picture", systemImage: "exclamationmark.triangle.fill")
                .font(.caption).foregroundStyle(.orange).lineLimit(2).minimumScaleFactor(0.8)
                .accessibilityLabel(Text("Check the number: this card has no picture to compare"))
        } else if let owned = result.ownership.text {
            Text(verbatim: owned).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    /// Beside what is said of the card, where there is room: it takes none from the name and the price.
    private var wrongCard: some View {
        Button { model.reject() } label: {
            Text("Wrong card").font(.footnote.weight(.semibold)).lineLimit(1)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(.quaternary, in: .capsule)
                // Easier to hit than it is tall, without coming near the prices.
                .padding(.vertical, 6)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.vertical, -6)
        .fixedSize()
        .layoutPriority(1)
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
    @Environment(\.priceText) private var priceText
    /// Of the row, which no chip is wider than: a price that is cut reads as another price.
    @State private var width = CGFloat.infinity

    var body: some View {
        let names = VersionName.names(versions)
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    if versions.isEmpty {
                        AtMostWide(width: width) {
                            Text(verbatim: priceText.text(prices, version: "")).font(.headline).lineLimit(1).minimumScaleFactor(0.3)
                        }
                    }
                    ForEach(versions, id: \.self) { version in
                        chip(version, name: names[version] ?? version).id(version)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .onChange(of: version, initial: true) { scroll.scrollTo(version) }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .frame(height: height)
    }

    private func chip(_ chip: String, name: String) -> some View {
        let selected = chip == version
        return Button { select(chip) } label: {
            AtMostWide(width: width) {
                VStack(spacing: 1) {
                    HStack(spacing: 3) {
                        if added.contains(chip) { Image(systemName: "checkmark").font(.caption2.bold()).accessibilityHidden(true) }
                        Text(verbatim: name).font(.caption)
                    }
                    Text(verbatim: priceText.text(prices, version: chip)).font(.subheadline.bold()).monospacedDigit()
                }
                .lineLimit(1)
                .minimumScaleFactor(0.3)
                .padding(.horizontal, 12)
            }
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

/// As wide as its content, but no wider than this, so that the texts shrink rather than being cut.
private struct AtMostWide: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        subviews.first?.sizeThatFits(offer(subviews)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        subviews.first?.place(at: bounds.origin, proposal: offer(subviews))
    }

    private func offer(_ subviews: Subviews) -> ProposedViewSize {
        ProposedViewSize(width: min(subviews.first?.sizeThatFits(.unspecified).width ?? 0, width), height: nil)
    }
}
