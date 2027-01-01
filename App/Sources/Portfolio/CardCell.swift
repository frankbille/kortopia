import KortopiaKit
import SwiftUI

/// A card in a grid: its picture, its name, a line about it and what it is worth.
struct CardCell: View {
    let card: SavedCard
    let detail: String
    /// How many we have of each version, where one card stands for all of them.
    var versions: String? = nil
    let value: String
    /// Copies, shown on the picture when there are several.
    var quantity = 0
    /// "2 of 4" on the picture: how many versions we have, where all of them count.
    var part: String? = nil
    /// Why the card isn't complete, where all versions count: what is missing, and what we have that doesn't count.
    var notes: [String] = []
    /// A checkmark on the picture, where cards that we don't have are shown too.
    var checked = false
    /// A card that we don't have.
    var dimmed = false
    /// The condition of the copies, short. Nil: none is set.
    var condition: String? = nil
    /// Which of the copies are graded. Nil: none.
    var graded: String? = nil
    /// One of the copies is graded and counts as one that isn't.
    var asUngraded = false
    /// What VoiceOver says: the card, and then how many we have.
    let spoken: AttributedString
    let state: Text
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Wider cards with the largest text sizes, so that names and prices have room.
    static func columns(_ typeSize: DynamicTypeSize) -> [GridItem] {
        let width: (min: CGFloat, max: CGFloat) = typeSize.isAccessibilitySize ? (260, 340) : (150, 220)
        return [GridItem(.adaptive(minimum: width.min, maximum: width.max), spacing: 14, alignment: .top)]
    }

    /// The number, and the version when it isn't the ordinary one, or when the card is there in others too.
    static func detail(_ card: SavedCard, version: String, among several: Bool = false) -> String {
        guard !version.isEmpty, version != "normal" || several else { return card.number }
        return "\(card.number) · \(VersionName.names(card.versions)[version] ?? VersionName.name(version))"
    }

    /// - Parameter known: false when the prices haven't come yet.
    static func value(_ worth: Portfolio.Worth?, known: Bool, _ priceText: PriceText) -> String {
        worth.map { priceText.worth($0) } ?? (known ? PriceText.none : PriceText.unknown)
    }

    /// What VoiceOver says of it. "–" says nothing when it is read aloud.
    static func spoken(_ worth: Portfolio.Worth?, known: Bool, _ priceText: PriceText) -> String {
        worth.map { priceText.spoken($0) } ?? (known ? PriceText.none : String(localized: "Price not fetched yet"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            CardImageView(card)
                .opacity(dimmed ? 0.4 : 1)
                .overlay(alignment: .topTrailing) {
                    if checked || quantity > 1 || part != nil { badge }
                }
                .overlay(alignment: .bottomLeading) {
                    if let graded { GradeTag(name: graded, font: .caption, lines: 2).minimumScaleFactor(0.7).padding(8) }
                }
                .padding(.bottom, 4)
            Text.name(of: card).font(.subheadline.weight(.semibold)).lineLimit(1)
            detailLine
            if let versions {
                Text(verbatim: versions).font(.caption).foregroundStyle(.secondary).lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
            }
            ForEach(notes, id: \.self) { note in
                Text(verbatim: note).font(.caption).foregroundStyle(.secondary).lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
            }
            if asUngraded {
                // Beside the price where there is room: the price never gives way to it.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        price.fixedSize()
                        AsUngraded().fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        price
                        AsUngraded()
                    }
                }
            } else {
                price
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken))
        .accessibilityValue(state)
        .accessibilityAddTraits(.isButton)
    }

    // A price broken over two lines reads as another price.
    private var price: some View { Text(verbatim: value).font(.subheadline.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5) }

    /// With the condition at its end, not by the price, which needs its line to itself.
    @ViewBuilder private var detailLine: some View {
        let text = Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).minimumScaleFactor(0.75)
        let lines = typeSize.isAccessibilitySize ? 2 : 1
        if let condition {
            let tag = ConditionTag(condition: condition)
            let beside = HStack(spacing: 6) {
                text.lineLimit(1)
                Spacer(minLength: 0)
                tag
            }
            if typeSize.isAccessibilitySize {
                // Under it when the whole detail doesn't fit beside the tag.
                ViewThatFits(in: .horizontal) {
                    beside
                    VStack(alignment: .leading, spacing: 2) {
                        text.lineLimit(lines)
                        tag
                    }
                }
            } else {
                beside
            }
        } else {
            text.lineLimit(lines)
        }
    }

    /// How many we have, and their conditions when one is set. With graded ones, what each is.
    static func state(_ start: String, _ copies: [PortfolioCopy], _ gradings: GradingList, asUngraded: Bool) -> Text {
        if copies.contains(where: { $0.grading != nil }), let kinds = CopyText.kinds(copies, gradings) {
            return Text(verbatim: ([start, kinds] + (asUngraded ? [String(localized: "as ungraded")] : [])).joined(separator: ", "))
        }
        let set = copies.contains { !$0.condition.isEmpty }
        return Text(verbatim: set ? "\(start), \(CardCondition.summary(copies))" : start)
    }

    private var badge: some View {
        HStack(spacing: part == nil ? 4 : 10) {
            if checked { Image(systemName: "checkmark") }
            if let part { Text(verbatim: part) }
            if quantity > 1 { Text(verbatim: "×\(quantity)") }
        }
        .font(.subheadline.bold()).monospacedDigit()
        .padding(.horizontal, 9).padding(.vertical, 4)
        .glassEffect(.regular, in: .capsule)
        .padding(6)
    }
}

extension CardCell {
    /// An entry of the portfolio.
    /// - Parameter underSet: the set's header says which language it is.
    init(portfolio: Portfolio, entry: PortfolioEntry, underSet: Bool, priceText: PriceText) {
        let detail = Self.detail(entry.card, version: entry.version, among: portfolio.several.contains(entry.card.id))
        let worth = portfolio.worth(of: entry), known = portfolio.prices[entry.card.id] != nil
        self.init(card: entry.card, detail: underSet || entry.card.isEnglish ? detail : "\(LanguageName.name(entry.card.language)) · \(detail)", value: Self.value(worth, known: known, priceText), quantity: entry.quantity, condition: CardCondition.shortSummary(entry.copies),
                  graded: portfolio.gradings.badge(entry.copies), asUngraded: worth?.asUngraded == true,
                  spoken: CardLabel.list(entry.card.spokenName, [entry.card.setLabel, detail, Self.spoken(worth, known: known, priceText)]),
                  state: Self.state(String(localized: "\(entry.quantity) cards"), entry.copies, portfolio.gradings, asUngraded: worth?.asUngraded == true))
    }
}

/// The condition, short, in a frame. No taller than a line of text.
struct ConditionTag: View {
    let condition: String

    var body: some View {
        Text(verbatim: condition).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.quaternary) }
            .fixedSize()
            // Takes no more height than the text, so that prices beside each other stay level.
            .padding(.vertical, -2)
    }
}

/// That a company has graded the copy, filled so that it isn't taken for a condition, which is framed.
struct GradeTag: View {
    let name: String
    var font = Font.caption2
    /// More than one: it wraps rather than being wider than its place.
    var lines = 1
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // Black and white themselves: a panel of glass greys the system's colours.
        let dark = colorScheme == .dark
        Text(verbatim: name).font(font.weight(.semibold)).foregroundStyle(dark ? .black : .white).lineLimit(lines)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(dark ? .white : .black, in: .rect(cornerRadius: 4))
            .fixedSize(horizontal: lines == 1, vertical: true)
            // As `ConditionTag`.
            .padding(.vertical, -2)
    }
}

/// Beside the price of a graded card when there is none for its grade: it is that of a card that isn't graded.
struct AsUngraded: View {
    var body: some View {
        Text("as ungraded").font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
    }
}

extension AttributedString {
    /// A number on a label, which VoiceOver says sign by sign.
    static func spelledOut(_ text: String) -> AttributedString {
        var text = AttributedString(text)
        text.accessibilitySpeechSpellsOutCharacters = true
        return text
    }

    /// "Number 00000123", as VoiceOver is told it.
    static func spokenNumber(_ number: String) -> AttributedString {
        AttributedString(String(localized: "Number") + ", ") + spelledOut(number)
    }
}
