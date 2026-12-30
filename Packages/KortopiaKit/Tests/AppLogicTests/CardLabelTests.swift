import CardScanner
import Foundation
import KortopiaKit
import Testing
@testable import AppLogic

struct CardLabels {
    @Test func englishIsTheSetsName() {
        let card = card("sv03.5-025", set: "151")
        #expect(card.setLabel == "151")
        #expect(card.setLabelWithLanguage == "English · 151")
        #expect(card.setText == "151")
        #expect(CardLabel.set("en/sv03.5") == nil)
    }

    @Test(arguments: [("ja", "Japanese · SV2a"), ("zh-tw", "Traditional Chinese · SV2a"), ("zh-cn", "Simplified Chinese · SV2a")])
    func othersAreLanguageAndCode(language: String, label: String) {
        let card = card("SV2a-025", set: "ポケモンカード151", language: language)
        #expect(card.setLabel == label)
        #expect(card.setText == "SV2a")
        #expect(SavedCard(card).setLabel == label)
        #expect(CardLabel.set("\(language)/SV2a") == label)
    }

    @Test func mixedLanguages() {
        #expect(!CardLabel.mixed([card(), card("sv01-002")]))
        #expect(CardLabel.mixed([card(), card(language: "ja")]))
    }

    @Test func namesAreSpokenInTheirLanguage() {
        #expect(card(name: "Pineco").spokenName.languageIdentifier == nil)
        #expect(card(name: "噴火龍ex", language: "zh-tw").spokenName.languageIdentifier == "zh-Hant")
        let list = CardLabel.list(card(name: "ピカチュウ", language: "ja").spokenName, ["025/165"])
        #expect(String(list.characters) == "ピカチュウ, 025/165")
        #expect(list.runs.map(\.languageIdentifier) == ["ja", nil])
    }
}
