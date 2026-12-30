import SwiftUI

extension Text {
    /// A card's or a set's name, with the characters of its language, and said in it by VoiceOver. English is as any text.
    static func name(_ name: String, in language: String) -> Text {
        guard let tag = CardLabel.tag(language) else { return Text(verbatim: name) }
        return Text(CardLabel.spoken(name, in: language)).typesettingLanguage(Locale.Language(identifier: tag))
    }

    static func name(of card: some LabelledCard) -> Text { name(card.name, in: card.language) }
}

extension LabelledCard {
    /// Where there is too little room for the set's label, the code at its end stays.
    var truncation: Text.TruncationMode { isEnglish ? .tail : .middle }
}
