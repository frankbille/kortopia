import KortopiaKit
import SwiftUI

/// The number of cards of a side, and which way they go. Theirs is mirrored, as their total is.
struct TradeReviewHeader: View {
    let side: TradeCard.Side
    let count: Int

    var body: some View {
        let ours = side == .ours
        let cards = String(localized: "\(count) cards")
        let way = ours ? String(localized: "out of your portfolio") : String(localized: "into your portfolio")
        HStack(spacing: 6) {
            if ours { SideBadge(side: side) }
            VStack(alignment: ours ? .leading : .trailing, spacing: 0) {
                Text(verbatim: side.name).font(.subheadline.weight(.semibold)).multilineTextAlignment(ours ? .leading : .trailing)
                Text(verbatim: cards).font(.title3.bold()).monospacedDigit()
                Text(verbatim: way).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(ours ? .leading : .trailing)
            }
            .frame(maxWidth: .infinity, alignment: ours ? .leading : .trailing)
            if !ours { SideBadge(side: side) }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .frame(maxHeight: .infinity)
        .background(Color(.secondarySystemFill))
        .overlay(alignment: .top) { side.color.frame(height: 4) }
        .clipShape(.rect(cornerRadius: 12))
        // With the largest text it would leave no room for the cards.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(side.name), \(cards) \(way)"))
        .accessibilityAddTraits(.isHeader)
    }
}

/// The cards of one side, with what isn't taken out first. Several beside each other where the column is wide.
struct TradeReviewColumn: View {
    let rows: [TradePlan.Row]
    @State private var width: CGFloat = 0

    var body: some View {
        let missing = rows.filter(\.isMissing), rest = rows.filter { !$0.isMissing }
        VStack(alignment: .leading, spacing: 4) {
            if !missing.isEmpty {
                Text("Not taken out").font(.caption.weight(.semibold)).foregroundStyle(.orange).accessibilityAddTraits(.isHeader)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                grid(missing)
                if !rest.isEmpty { Divider() }
            }
            grid(rest)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func grid(_ rows: [TradePlan.Row]) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: max(1, Int((width + 6) / 216)))
        return LazyVGrid(columns: columns, spacing: 4) {
            ForEach(rows) { TradeReviewRow(row: $0) }
        }
    }
}

private extension TradePlan.Row {
    var missing: TradePlan.Missing? { if case .missing(let why) = fate { why } else { nil } }
    var isMissing: Bool { missing != nil }
    /// With the condition and grading of the copy that goes out.
    var shown: TradeCard {
        var card = card
        card.condition = condition
        card.grading = grading
        return card
    }
}

/// One card, or several alike, and what there is to say about it.
private struct TradeReviewRow: View {
    let row: TradePlan.Row
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.gradings) private var gradings

    private var card: SavedCard { row.card.card }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            // With very large text the reason comes first, so that it shows without scrolling.
            if typeSize.isAccessibilitySize { reasons }
            HStack(alignment: .top, spacing: 6) {
                picture
                VStack(alignment: .leading, spacing: 1) {
                    Text.name(of: card).font(.subheadline.weight(.semibold)).lineLimit(typeSize >= .xxLarge ? 3 : 2)
                    setLine
                    VersionAndCondition(card: row.shown, lines: 2)
                    // Which slab goes.
                    if let number = row.grading?.number {
                        Text("Number \(number)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !typeSize.isAccessibilitySize { reasons }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(row.isMissing ? Color.orange.opacity(0.16) : Color(.quaternarySystemFill), in: .rect(cornerRadius: 10))
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken))
    }

    /// Wrapped under the whole row, which a narrow column needs.
    private var reasons: some View {
        ForEach(notes, id: \.self) { note in
            Text("\(Image(systemName: "exclamationmark.triangle.fill")) \(note)")
                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var picture: some View {
        CardImageView(card)
            .frame(width: 34, height: 48)
            .opacity(row.isMissing ? 0.4 : 1)
            .overlay(alignment: .bottomTrailing) {
                if row.count > 1 {
                    Text(verbatim: "×\(row.count)").font(.caption.bold()).monospacedDigit().dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(.black.opacity(0.75), in: .capsule)
                        .foregroundStyle(.white)
                        .fixedSize()
                }
            }
    }

    /// The set gives way before the number does. With large text each has lines of its own.
    @ViewBuilder private var setLine: some View {
        if card.isEnglish { englishSetLine } else {
            LanguageSetLine(card: card, numberOnly: row.card.numberOnly).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var englishSetLine: some View {
        let large = typeSize >= .xxLarge
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            Text(verbatim: card.setName).lineLimit(large ? 2 : 1)
            HStack(spacing: 3) {
                if !large { Text(verbatim: " ·").foregroundStyle(.secondary) }
                if row.card.numberOnly { Image(systemName: "exclamationmark.triangle.fill") }
                Text(verbatim: card.number).lineLimit(1)
            }
            .foregroundStyle(row.card.numberOnly ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            .fixedSize()
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    /// Why it isn't taken out, or how the portfolio's copy differs.
    private var notes: [String] {
        switch row.missing {
        case TradePlan.Missing.none?: [String(localized: "Not in your portfolio")]
        case .otherVersions(let versions)?:
            [String(localized: "You only have it as \(versions.map { VersionName.names(card.versions)[$0] ?? VersionName.name($0) }.joined(separator: ", "))")]
        case .tooFew(let count)?: [String(localized: "You only have \(count) in this version")]
        case .onlyGraded(let graded)?:
            [String(localized: "You only have it as \(graded.map(gradings.name).joined(separator: ", "))")]
        case .tooFewUngraded(let count)?: [String(localized: "You only have \(count) that isn't graded")]
        case .gradingGone(let grading)?: [String(localized: "You no longer have it as \(gradings.name(grading))")]
        case nil:
            if !row.differs { [] }
            else if row.condition.isEmpty { [String(localized: "No condition in your portfolio")] }
            else { [String(localized: "\(CardCondition.name(row.condition)) in your portfolio")] }
        }
    }

    private var spoken: AttributedString {
        var parts: [String] = []
        if row.count > 1 { parts.append("×\(row.count)") }
        parts += [card.setLabel, card.number]
        if !row.card.version.isEmpty { parts.append(row.card.versionName) }
        if let grading = row.grading { parts.append(gradings.name(grading)) }
        if !row.condition.isEmpty { parts.append(CardCondition.name(row.condition)) }
        var texts = parts.map { AttributedString($0) }
        if let number = row.grading?.number { texts.append(.spokenNumber(number)) }
        texts += notes.map { AttributedString($0) }
        if row.card.numberOnly { texts.append(AttributedString(String(localized: "Check the number: this card has no picture to compare"))) }
        return CardLabel.list([card.spokenName] + texts)
    }
}
