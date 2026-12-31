import CardScanner
import Foundation
import KortopiaKit

/// What tells which card it is, of one in the scanner's list and of a saved one alike.
nonisolated protocol LabelledCard {
    var id: String { get }
    var name: String { get }
    var setID: String { get }
    var setName: String { get }
}

extension Card: nonisolated LabelledCard {}
extension SavedCard: nonisolated LabelledCard {}

nonisolated extension LabelledCard {
    var language: String { CardLabel.language(of: id) }
    var isEnglish: Bool { language == "en" }

    /// Instead of the set's name where there is little room: a Japanese or Chinese name is hard to tell apart, and the set's id is
    /// printed on those cards. It isn't on English ones.
    var setLabel: String { isEnglish ? setName : setLabelWithLanguage }

    /// Among cards in several languages, where English ones say theirs too.
    var setLabelWithLanguage: String { "\(LanguageName.name(language)) · \(setText)" }

    /// The set's name in English, and else what is printed on the card.
    var setText: String { isEnglish ? setName : setID }

    /// The name, for VoiceOver to say in the card's language.
    var spokenName: AttributedString { CardLabel.spoken(name, in: language) }
}

nonisolated enum CardLabel {
    /// Of a card id, or of a set's with its language first.
    static func language(of id: String) -> String { String(id.prefix { $0 != "/" }) }

    /// "Japanese · SV2a" of the set "ja/SV2a". Nil for an English set, whose name says it all.
    static func set(_ key: String) -> String? {
        let language = language(of: key)
        return language == "en" ? nil : "\(LanguageName.name(language)) · \(key.drop { $0 != "/" }.dropFirst())"
    }

    static func mixed(_ cards: [some LabelledCard]) -> Bool { Set(cards.map(\.language)).count > 1 }

    /// As the system knows a language of a card id. Nil for English, which is left as it is.
    static func tag(_ language: String) -> String? {
        switch language {
        case "en": nil
        case "zh-tw": "zh-Hant"
        case "zh-cn": "zh-Hans"
        default: language
        }
    }

    static func spoken(_ text: String, in language: String) -> AttributedString {
        var spoken = AttributedString(text)
        if let tag = tag(language) { spoken.languageIdentifier = tag }
        return spoken
    }

    /// Parts that VoiceOver reads one after another, each in its own language.
    static func list(_ parts: [AttributedString]) -> AttributedString {
        parts.dropFirst().reduce(into: parts.first ?? AttributedString()) {
            $0.append(AttributedString(", "))
            $0.append($1)
        }
    }

    static func list(_ first: AttributedString, _ rest: [String]) -> AttributedString {
        list([first] + rest.map { AttributedString($0) })
    }
}
