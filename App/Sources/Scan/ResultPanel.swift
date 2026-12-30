import CardScanner
import SwiftUI

struct ResultPanel: View {
    let model: ScanModel

    var body: some View {
        switch model.state {
        case .idle:
            message("viewfinder", Text("Point the camera at a card"))
        case .looking:
            message("sparkle.magnifyingglass", Text("Looking…"))
        case .unknownSet(let number):
            message("questionmark.square.dashed", Text("\(Self.padded(number)): that set isn't in Kortopia yet"))
        case .otherLanguage(let script, let coming):
            message("questionmark.square.dashed", Self.otherLanguage(script, coming: coming))
        case .fetching(let fetching):
            FetchingCards(fetching: fetching, trouble: model.known.trouble())
        case .failed(let reason):
            message("exclamationmark.triangle", Text("The scanner couldn't start"), detail: reason)
        case .choose(let cards):
            chooser(cards)
        case .found(let result):
            FoundPanel(model: model, result: result)
        }
    }

    private func message(_ symbol: String, _ text: Text, detail: String? = nil) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
            text.font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            if let detail { Text(verbatim: detail).font(.caption2).foregroundStyle(.secondary).lineLimit(3) }
        }
        .padding(20)
    }

    private func chooser(_ cards: [Card]) -> some View {
        let mixed = CardLabel.mixed(cards)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Which one is it?").font(.headline).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                KeepScanningButton { model.leaveChoices() }
            }
            .padding(.leading, 16)
            .padding(.trailing, 14)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(cards) { card in
                        Button { model.preview(card) } label: {
                            VStack(spacing: 3) {
                                // Gives way to the lines under it, of which there are three in other languages.
                                CardImageView(card).frame(width: 90).frame(maxHeight: 126)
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

    static func otherLanguage(_ script: CardScript, coming: Bool) -> Text {
        guard let language = LanguageName.name(script) else { return Text("That card isn't in Kortopia yet") }
        return coming ? Text("\(language): the cards are still being fetched") : Text("\(language): that card isn't in Kortopia yet")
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
