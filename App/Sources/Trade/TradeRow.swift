import KortopiaKit
import SwiftUI

/// One card of a side. All rows are as tall at one text size, with and without a price, so nothing moves when prices come.
struct TradeRow: View {
    let row: Trade.Comparison.Row
    /// The move button is at the edge towards the other side.
    let moveFirst: Bool
    let open: () -> Void
    let move: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.priceText) private var priceText
    @Environment(\.gradings) private var gradings

    private var card: SavedCard { row.card.card }

    var body: some View {
        HStack(spacing: 8) {
            if moveFirst { moveButton }
            Button(action: open) { content.contentShape(.rect) }
                .buttonStyle(.plain)
            if !moveFirst { moveButton }
        }
        // One element for VoiceOver, which gets the swipes as its actions by itself.
        .accessibilityRepresentation { Button(action: open) { Text(row.spoken(priceText, gradings)) } }
    }

    private var moveButton: some View {
        Button(action: move) {
            Image(systemName: row.card.side.arrow)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var content: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                picture
                name.lineLimit(2)
                setLine(lines: 2)
                VersionAndCondition(card: row.card)
                worth
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 10) {
                picture
                VStack(alignment: .leading, spacing: 1) {
                    // A grade is beside the name, where there is room: under it, it and "as ungraded" leave none for the version.
                    HStack(spacing: 6) {
                        name.lineLimit(1)
                        if let grading = row.card.grading {
                            Spacer(minLength: 0)
                            GradeTag(name: gradings.name(grading))
                        }
                    }
                    setLine(lines: 1)
                    HStack(spacing: 6) {
                        VersionAndCondition(card: row.card, graded: false)
                        Spacer(minLength: 0)
                        worth.layoutPriority(1)
                    }
                }
            }
        }
    }

    private var picture: some View { CardImageView(card).frame(width: 44, height: 62) }

    private var name: some View { Text.name(of: card).font(.headline) }

    /// The set gives way before the number does. With very large text each has lines of its own.
    @ViewBuilder private func setLine(lines: Int) -> some View {
        if card.isEnglish {
            let layout = lines == 1 ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(alignment: .leading))
            layout {
                Text(verbatim: lines == 1 ? "\(card.setName) · " : card.setName).lineLimit(lines)
                HStack(spacing: 3) {
                    if row.card.numberOnly { Image(systemName: "exclamationmark.triangle.fill") }
                    Text(verbatim: card.number).lineLimit(1)
                }
                .foregroundStyle(row.card.numberOnly ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .fixedSize()
            }
            .font(.caption).foregroundStyle(.secondary)
        } else {
            LanguageSetLine(card: card, numberOnly: row.card.numberOnly).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var worth: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(verbatim: CardCell.value(row.worth, known: row.known, priceText))
                .font(row.worth == nil ? .subheadline : .subheadline.bold())
                .foregroundStyle(row.worth == nil ? .secondary : .primary)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                .layoutPriority(1)
            if row.card.grading != nil, row.worth != nil { AsUngraded() }
        }
    }
}

/// Left out only when the card has none.
struct VersionAndCondition: View {
    let card: TradeCard
    var lines = 1
    /// False where the grade is shown elsewhere.
    var graded = true
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.gradings) private var gradings

    var body: some View {
        HStack(spacing: 4) {
            if !card.version.isEmpty {
                Text(verbatim: card.versionName).font(.caption).foregroundStyle(.secondary).lineLimit(lines)
            }
            if let grading = card.grading {
                if graded { GradeTag(name: gradings.name(grading), lines: typeSize.isAccessibilitySize ? 3 : 1) }
            } else if !card.condition.isEmpty {
                ConditionTag(condition: CardCondition.short(card.condition)).fixedSize()
            }
        }
    }
}

extension TradeCard {
    var versionName: String { VersionName.names(card.versions)[version] ?? VersionName.name(version) }
}

extension Trade.Comparison.Row {
    /// What VoiceOver is told about a card of the trade: the side first. Several of the same card are counted.
    func spoken(_ priceText: PriceText, _ gradings: GradingList, count: Int = 1) -> AttributedString {
        var parts: [String] = []
        if count > 1 { parts.append("×\(count)") }
        parts += [card.card.setLabel, card.card.number]
        if !card.version.isEmpty { parts.append(card.versionName) }
        if let grading = card.grading {
            parts.append(gradings.name(grading))
        } else if !card.condition.isEmpty {
            parts.append(CardCondition.name(card.condition))
        }
        parts.append(CardCell.spoken(worth, known: known, priceText))
        if card.grading != nil, worth != nil { parts.append(String(localized: "as ungraded")) }
        if card.numberOnly { parts.append(String(localized: "Check the number: this card has no picture to compare")) }
        return CardLabel.list([AttributedString(card.side.name), card.card.spokenName] + parts.map { AttributedString($0) })
    }
}
