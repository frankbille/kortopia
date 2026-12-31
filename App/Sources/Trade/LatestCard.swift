import KortopiaKit
import SwiftUI

/// The card that was just scanned, with the two things to do about it. What was removed takes its place until the next scan.
struct LatestCard: View {
    let model: ScanModel
    /// A tall place, with the buttons under the texts.
    var tall = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.priceText) private var priceText
    @Environment(\.gradings) private var gradings

    private var trade: Trade { model.trade }

    var body: some View {
        Group {
            switch model.state {
            case .failed(let reason):
                message("exclamationmark.triangle", Text("The scanner couldn't start"), detail: reason)
            case .unknownSet(let number, let coming):
                message(ResultPanel.unknownSet(number, coming: coming, hindrance: model.known.hindrance))
            case .otherLanguage(let script, let coming):
                message(ResultPanel.otherLanguage(script, coming: coming, hindrance: model.known.hindrance))
            // Without the cards: there is no room for them, and a trade is no time to look.
            case .knownPicture(let script, _):
                message(Notice(text: Text(ResultPanel.knownPicture(script))))
            case .fetching(let fetching) where trade.latestID == nil && trade.lastRemoval == nil && trade.finished == nil:
                FetchingCards(fetching: fetching, hindrance: model.known.hindrance, small: true)
            default:
                if let removed = trade.lastRemoval {
                    removal(removed)
                } else if trade.finished != nil, trade.cards.isEmpty {
                    finished
                } else if let id = trade.latestID, let row = trade.row(id) {
                    card(row)
                } else {
                    message("viewfinder", Text("Point the camera at a card"))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The undo also goes by itself.
        .animation(animation, value: trade.lastRemoval == nil)
    }

    private func message(_ notice: Notice) -> some View {
        message("questionmark.square.dashed", notice.text, detail: notice.detail)
    }

    private func message(_ symbol: String, _ text: Text, detail: String? = nil) -> some View {
        let layout = tall ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Image(systemName: symbol).font(.title).foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(spacing: 2) {
                text.font(.headline).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.6)
                if let detail {
                    Text(verbatim: detail).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private func card(_ row: Trade.Comparison.Row) -> some View {
        let side = row.card.side, saved = row.card.card
        let count = trade.cards.count { $0.side == side && $0.card.id == saved.id }
        let picture = Button { trade.open(row.id) } label: {
            CardImageView(saved)
                .overlay(alignment: .bottomTrailing) {
                    if count > 1 {
                        Text(verbatim: "×\(count)").font(.caption.bold()).monospacedDigit()
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(.black.opacity(0.75), in: .capsule)
                            .padding(2)
                    }
                }
                // Whose it is, also without telling the colours apart.
                .overlay(alignment: .topLeading) { SideBadge(side: side, size: 22).offset(x: -5, y: -5) }
        }
        .buttonStyle(.plain)
        let name = Text.name(of: saved).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
        let set = Group {
            if saved.isEnglish {
                HStack(spacing: 0) {
                    Text(verbatim: "\(saved.setName) · ").lineLimit(1)
                    Text(verbatim: saved.number).lineLimit(1).fixedSize()
                }
            } else {
                LanguageSetLine(card: saved)
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        let price = HStack(alignment: .firstTextBaseline, spacing: 4) {
            if row.card.numberOnly { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            Text(verbatim: CardCell.value(row.worth, known: row.known, priceText))
                .foregroundStyle(row.worth == nil ? .secondary : .primary)
            // Where it is narrow, the price shrinks a little rather than leaving this unsaid.
            if row.card.grading != nil, row.worth != nil { AsUngraded().layoutPriority(1) }
        }
        .font(.title3.weight(row.worth == nil ? .regular : .bold))
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        // Where four lines don't fit, the version shares the last one, and gives way to the price.
        let texts = ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 1) {
                name
                set
                VersionAndCondition(card: row.card)
                price
            }
            VStack(alignment: .leading, spacing: 1) {
                name
                set
                HStack(spacing: 6) {
                    VersionAndCondition(card: row.card)
                    price.layoutPriority(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        let buttons = HStack(spacing: 8) {
            round(side.arrow, Text("Move to the other side")) { trade.move(row.id) }
            round("xmark", Text("Remove")) { trade.remove(row.id) }
        }
        let content = Group {
            if tall {
                HStack(spacing: 16) {
                    picture.frame(width: 140)
                    VStack(spacing: 14) {
                        texts.frame(maxHeight: .infinity)
                        buttons.frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .padding(16)
            } else {
                HStack(spacing: 10) {
                    // The texts need the width.
                    picture.frame(maxWidth: 52)
                    texts
                    buttons
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        // The side it is on.
        .overlay(alignment: side == .ours ? .leading : .trailing) {
            Capsule().fill(side.color).frame(width: 6).padding(.vertical, 14).padding(.horizontal, 3)
        }
        // One element for VoiceOver, as the rows are.
        return content.accessibilityRepresentation {
            Button { trade.open(row.id) } label: { Text(row.spoken(priceText, gradings, count: count)) }
                .accessibilityHint(Text("Shows a larger picture"))
                .accessibilityAction(named: Text("Move to the other side")) { _ = trade.move(row.id) }
                .accessibilityAction(named: Text("Remove")) { _ = trade.remove(row.id) }
        }
    }

    private func round(_ symbol: String, _ label: Text, _ action: @escaping () -> Bool) -> some View {
        Button { _ = withAnimation(animation) { action() } } label: {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.14), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func removal(_ removed: [TradeCard]) -> some View {
        HStack(spacing: 12) {
            if removed.count == 1, let one = removed.first { CardImageView(one.card).opacity(0.5) }
            Text("\(removed.count) cards removed from the list").font(.subheadline).lineLimit(3).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
            UndoButton(undo: trade.undoRemoval)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// After a finished trade, until the next card.
    private var finished: some View {
        HStack(spacing: 12) {
            Text("Portfolio updated").font(.subheadline).lineLimit(3).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
            UndoButton(undo: trade.undoFinished)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var animation: Animation? { reduceMotion ? nil : .snappy(duration: 0.25) }
}

struct UndoButton: View {
    let undo: () -> Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { _ = withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { undo() } } label: {
            Label("Undo", systemImage: "arrow.uturn.backward").labelStyle(.titleAndIcon).font(.headline).lineLimit(1).fixedSize()
                .frame(minHeight: 30)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
    }
}
