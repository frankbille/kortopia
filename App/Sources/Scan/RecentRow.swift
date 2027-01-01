import CardScanner
import SwiftUI

/// A scanned card in the list: what it is, and what was added from this scan.
struct RecentRow: View {
    let model: ScanModel
    let scan: RecentScan
    let remove: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.priceText) private var priceText

    var body: some View {
        let lines = model.lines(scan), owned = model.ownership(of: scan).text
        // With very large text the picture is above, to leave the text the whole width.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            CardImageView(scan.card).frame(width: 60, height: 84)
            VStack(alignment: .leading, spacing: 6) {
                texts(owned: owned, lines: lines)
                ForEach(lines) { line in
                    // The first line's price is one of the texts above.
                    if line.id != lines.first?.id {
                        Text(verbatim: price(line.version)).font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityHidden(true)
                    }
                    AddControls(added: line.added, available: model.portfolio.available, card: scan.card.spokenName, compact: true,
                                add: { model.add(to: scan.id, version: line.version) },
                                undo: { model.undo(from: scan.id, version: line.version) })
                        // With two versions, VoiceOver says which one the buttons are for.
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(Text(verbatim: lines.count > 1 ? name(line.version) : ""))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay(alignment: .topTrailing) { removeButton }
    }

    /// One element for VoiceOver, with the price of every version.
    private func texts(owned: String?, lines: [ScanModel.Line]) -> some View {
        let added = lines.map(\.added).reduce(0, +)
        // A card chosen by hand says so beside its name, and for VoiceOver: no scan is behind it.
        let found = scan.byHand ? [String(localized: "Found by hand")] : []
        let spoken = CardLabel.list(scan.card.spokenName, [scan.card.setLabel, scan.card.displayNumber, owned].compactMap { $0 }
            + lines.map { price($0.version) } + found)
        return VStack(alignment: .leading, spacing: 2) {
            Group {
                HStack(spacing: 4) {
                    Text.name(of: scan.card).font(.headline)
                    if scan.byHand {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(verbatim: "\(scan.card.setLabel) · \(scan.card.displayNumber)").font(.caption).foregroundStyle(.secondary)
            }
            // Room for the X.
            .padding(.trailing, typeSize.isAccessibilitySize ? 0 : 28)
            if let owned {
                HStack(spacing: 4) {
                    Image(systemName: "square.stack")
                    Text(verbatim: owned)
                }
                .font(.footnote.weight(.semibold))
            }
            if let first = lines.first { Text(verbatim: price(first.version)).font(.subheadline) }
        }
        // All of the price, also in a tall row with very large text.
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken))
        .accessibilityValue(added > 0 ? Text("Added (\(added))") : Text(verbatim: ""))
    }

    private var removeButton: some View {
        Button(action: remove) {
            Image(systemName: "xmark")
                .font(.footnote.bold())
                // It has a corner of the row, and stays in it with very large text.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .offset(x: 14, y: -12)
        .accessibilityLabel(Text("Remove from list"))
    }

    private func name(_ version: String) -> String {
        VersionName.names(scan.card.versions)[version] ?? VersionName.name(version)
    }

    private func price(_ version: String) -> String {
        let price = priceText.text(model.portfolio.prices[scan.card.id], version: version)
        return version.isEmpty ? price : "\(name(version)) · \(price)"
    }
}
