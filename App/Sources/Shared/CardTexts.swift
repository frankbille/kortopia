import KortopiaKit
import SwiftUI

extension Text {
    /// A card's or a set's name, with the characters of its language, and said in it by VoiceOver. English is as any text.
    static func name(_ name: String, in language: String) -> Text {
        guard let tag = CardLabel.tag(language) else { return Text(verbatim: name) }
        return Text(CardLabel.spoken(name, in: language)).typesettingLanguage(Locale.Language(identifier: tag))
    }

    static func name(of card: some LabelledCard) -> Text { name(card.name, in: card.language) }
}

/// The set and number of a card in another language than English where there is little room: on one line, else with the
/// language above the set's code, so that neither is cut.
struct LanguageSetLine: View {
    let card: SavedCard
    /// Only the number says which card it is.
    var numberOnly = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line("\(card.setLabel) · ")
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: LanguageName.name(card.language)).lineLimit(1).minimumScaleFactor(0.6)
                    // Smaller only when the width asks for it.
                    .fixedSize(horizontal: false, vertical: true)
                line("\(card.setID) · ")
            }
        }
    }

    private func line(_ set: String) -> some View {
        HStack(spacing: 0) {
            Text(verbatim: set).lineLimit(1)
            HStack(spacing: 3) {
                if numberOnly { Image(systemName: "exclamationmark.triangle.fill") }
                Text(verbatim: card.number).lineLimit(1)
            }
            .foregroundStyle(numberOnly ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        }
    }
}
