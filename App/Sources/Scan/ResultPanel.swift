import CardScanner
import SwiftUI

/// What a panel says about a card that it can't show.
struct Notice {
    let text: Text
    var detail: String?
}

struct ResultPanel: View {
    let model: ScanModel

    var body: some View {
        switch model.state {
        case .idle:
            message("viewfinder", Text("Point the camera at a card"))
        case .looking:
            message("sparkle.magnifyingglass", Text("Looking…"))
        case .unknownSet(let number, let coming):
            message(Self.unknownSet(number, coming: coming, hindrance: model.known.hindrance))
        case .otherLanguage(let script, let coming):
            message(Self.otherLanguage(script, coming: coming, hindrance: model.known.hindrance))
        case .knownPicture(let script, let cards):
            knownPicture(script, cards)
        case .fetching(let fetching):
            FetchingCards(fetching: fetching, hindrance: model.known.hindrance)
        case .failed(let reason):
            message("exclamationmark.triangle", Text("The scanner couldn't start"), detail: reason)
        case .choose(let cards):
            chooser(cards)
        case .found(let result):
            FoundPanel(model: model, result: result)
        }
    }

    private func message(_ notice: Notice) -> some View {
        message("questionmark.square.dashed", notice.text, detail: notice.detail)
    }

    private func message(_ symbol: String, _ text: Text, detail: String? = nil) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
            text.font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            if let detail { Text(verbatim: detail).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(3) }
        }
        .padding(20)
    }

    private func chooser(_ cards: [Card]) -> some View {
        row(Text("Which one is it?"), cards, mixed: CardLabel.mixed(cards), leave: model.leaveChoices, tap: model.preview)
    }

    /// Cards with the same picture as the one in the hand. Faded, so that none of them passes for a found card.
    private func knownPicture(_ script: CardScript?, _ cards: [Card]) -> some View {
        // Each says its language: that is what tells them from the card in the hand.
        row(Text(Self.knownPicture(script)), cards, mixed: true, pictureOpacity: 0.6, leave: model.leaveKnownPicture, tap: model.lookCloser)
    }

    private func row(_ title: Text, _ cards: [Card], mixed: Bool, pictureOpacity: Double = 1, leave: @escaping () -> Void,
                     tap: @escaping (Card) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                title.font(.headline).lineLimit(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                    // Both lines, also where the pictures have to shrink for them.
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                KeepScanningButton(action: leave)
            }
            .padding(.leading, 16)
            .padding(.trailing, 14)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(cards) { card in
                        Button { tap(card) } label: {
                            VStack(spacing: 3) {
                                // Gives way to the lines under it, of which there are three in other languages.
                                CardImageView(card).frame(width: 90).frame(maxHeight: 126).opacity(pictureOpacity)
                                Text(card.displayNumber).font(.caption.bold())
                                Group {
                                    if mixed || !card.isEnglish {
                                        Text(verbatim: LanguageName.name(card.language)).minimumScaleFactor(0.6)
                                    }
                                    Text.name(card.setText, in: card.language)
                                }
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                // All of each line, also where the picture has to shrink for it.
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(width: 100)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(spoken(card, mixed: mixed)))
                        .accessibilityHint(Text("Shows a larger picture"))
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.top, 14).padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func spoken(_ card: Card, mixed: Bool) -> AttributedString {
        CardLabel.list(card.spokenName, [mixed ? card.setLabelWithLanguage : card.setLabel, card.displayNumber])
    }

    static func unknownSet(_ number: String, coming: Bool, hindrance: String?) -> Notice {
        let number = padded(number)
        guard coming else { return Notice(text: Text("\(number): that set isn't in Kortopia yet")) }
        guard let hindrance else { return Notice(text: Text("\(number): some cards are still being fetched")) }
        return Notice(text: Text("\(number): some cards haven't been fetched yet"), detail: hindrance)
    }

    static func otherLanguage(_ script: CardScript?, coming: Bool, hindrance: String?) -> Notice {
        let language = script.flatMap(LanguageName.name)
        guard coming else {
            return Notice(text: language.map { Text("\($0): that card isn't in Kortopia yet") } ?? Text("That card isn't in Kortopia yet"))
        }
        guard let hindrance else {
            return Notice(text: language.map { Text("\($0): some cards are still being fetched") } ?? Text("Some cards are still being fetched"))
        }
        return Notice(text: language.map { Text("\($0): some cards haven't been fetched yet") } ?? Text("Some cards haven't been fetched yet"),
                      detail: hindrance)
    }

    /// Whole sentences, as the language can't be put into one in Danish.
    static func knownPicture(_ script: CardScript?) -> LocalizedStringResource {
        switch script {
        case nil: "We know this picture, but not this card"
        case .latin: "We know this picture, but not in this language"
        case .japanese: "We know this picture, but not in Japanese"
        case .traditional: "We know this picture, but not in Traditional Chinese"
        case .simplified: "We know this picture, but not in Simplified Chinese"
        case .chinese: "We know this picture, but not in Chinese"
        }
    }

    /// The number as printed on cards: "12/86" is "012/086".
    static func padded(_ number: String) -> String {
        number.split(separator: "/").map { Int($0).map { String(format: "%03d", $0) } ?? String($0) }.joined(separator: "/")
    }
}

/// Puts away what the panel shows, ready for the next card. In the same corner whatever is put away.
struct KeepScanningButton: View {
    let action: () -> Void

    var body: some View {
        Button {
            action()
            // What had VoiceOver's attention is gone.
            AccessibilityNotification.Announcement(String(localized: "Point the camera at a card")).post()
        } label: {
            Image(systemName: "xmark")
                .font(.footnote.bold())
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(.quaternary, in: .circle)
                // Easy to hit: taps around it count too, without a taller row.
                .padding(8)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(-8)
        .accessibilityLabel(Text("Keep scanning"))
    }
}
