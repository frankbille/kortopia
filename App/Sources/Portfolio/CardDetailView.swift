import KortopiaKit
import SwiftUI

/// A card with all our copies of it, whatever their version.
struct CardDetailView: View {
    private let portfolio: Portfolio
    /// To open the set of the card. Nil: the card was opened from its set, which is right behind it.
    private let cardList: CardList?
    /// The set whose versions are all counted. Nil: they aren't, or the card wasn't opened from its set.
    private let masterOf: SetModel?
    @State private var copies: CardCopies
    @State private var openSet: SetModel?
    /// The copies that the user is asked about, as they were when it was asked.
    @State private var removing: [CopyLine] = []
    @State private var confirmRemove = false
    @State private var conditionHelp = false
    /// The explanation of the price, with text too large for a popover.
    @State private var priceHelp = false
    /// The line whose grading is chosen, as it was when it was tapped. Here: the row can go away under the sheet.
    @State private var grading: CopyLine?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.priceText) private var priceText

    /// The chips under the picture are this wide, and as tall as a slab of that width is. The row is kept at that
    /// height, so that it takes no room from the picture.
    private static let chipWidth = 52.0
    /// Space under the chips row. The list row's rounded bottom corner would otherwise cut the bottom corner of a
    /// chip at one of its edges, also of one scrolled there. The picture keeps its size: it is bounded by the height
    /// it is offered, not by the row.
    private static let chipRowBottomSpace = 28.0

    /// - Parameter version: the one that was tapped, whose lines come first.
    init(portfolio: Portfolio, card: SavedCard, version: String? = nil, cardList: CardList? = nil, masterOf: SetModel? = nil) {
        (self.portfolio, self.cardList, self.masterOf) = (portfolio, cardList, masterOf)
        _copies = State(initialValue: CardCopies(portfolio: portfolio, card: card, opened: version))
    }

    private var card: SavedCard { copies.card }

    var body: some View {
        // Expensive, and needed in several places: worked out once here and passed on.
        let lines = copies.lines, names = copies.names
        let shown = copies.choice.line(in: lines), chipsShown = copies.choice.showsChips(in: lines)
        NavigationStack {
            GeometryReader { geometry in
                if geometry.size.width > 600 {
                    HStack(spacing: 0) {
                        pictureColumn(lines, names, shown, chipsShown).padding(20).frame(width: geometry.size.width * 0.45)
                        list(pictureHeight: nil, lines, names, shown, chipsShown)
                    }
                } else {
                    // Lower on a small phone, so that our copies show under it.
                    list(pictureHeight: min(380, geometry.size.height * 0.45), lines, names, shown, chipsShown)
                }
            }
            .navigationTitle(Text.name(of: card))
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(role: .close) { dismiss() } }
            }
            .navigationDestination(item: $openSet) { SetView(portfolio: portfolio, model: $0) }
        }
        .presentationSizing(.page)
        .saveFailedAlert(portfolio, active: openSet == nil)
        .sheet(isPresented: $conditionHelp) { ConditionHelp() }
        .sheet(isPresented: $priceHelp) { HelpSheet(text: PriceHelpText(portfolio.total(of: lines).worth).text) }
        .sheet(item: $grading) { GradingSheet(copies: copies, line: $0) }
        // Set here and not from the start, so that it is presented.
        .onAppear {
            portfolio.prices.load([card.id])
            if let copy = DebugLaunch.copy, copies.lines.indices.contains(copy) { copies.choose(copies.lines[copy]) }
            if DebugLaunch.screen == "condition-help" { conditionHelp = true }
            if DebugLaunch.screen?.hasPrefix("grading") == true {
                grading = copies.lines.first { ($0.grading != nil) == (DebugLaunch.screen == "grading-edit") }
            }
        }
    }

    private func showSet() {
        guard let cardList else { return dismiss() }
        // Once, also with a double tap.
        guard openSet == nil else { return }
        openSet = SetModel(id: card.setKey, name: card.setName, portfolio: portfolio, list: cardList)
    }

    private func slabLabel(for grading: Grading) -> SlabLabel {
        SlabLabel.label(card: card, releaseDate: copies.releaseDate, grading: grading, list: portfolio.gradings, designs: SlabDesign.codes)
    }

    /// The large picture: the slab when the shown line is graded, the card's picture as before otherwise.
    private func picture(_ shown: CopyLine?) -> some View {
        Group {
            if let line = shown, let grading = line.grading {
                let label = slabLabel(for: grading)
                SlabView(label: label, card: card, design: SlabDesign.design(for: grading, label: label))
            } else {
                CardImageView(card, size: .large)
            }
        }
        .shadow(radius: 8, y: 4)
    }

    @ViewBuilder
    private func pictureColumn(_ lines: [CopyLine], _ names: [String: String], _ shown: CopyLine?, _ chipsShown: Bool) -> some View {
        if chipsShown {
            VStack(spacing: 12) {
                picture(shown)
                chips(lines, names, shown)
            }
        } else {
            picture(shown)
        }
    }

    @ViewBuilder
    private func pictureRow(maxHeight: CGFloat, _ lines: [CopyLine], _ names: [String: String], _ shown: CopyLine?, _ chipsShown: Bool) -> some View {
        if chipsShown {
            VStack(spacing: 10) {
                picture(shown)
                    .frame(maxHeight: maxHeight)
                    .frame(maxWidth: .infinity)
                chips(lines, names, shown)
                    .padding(.bottom, Self.chipRowBottomSpace)
            }
        } else {
            picture(shown)
                .frame(maxHeight: maxHeight)
                .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func chips(_ lines: [CopyLine], _ names: [String: String], _ shown: CopyLine?) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(lines) { line in
                        chip(for: line, shown: shown?.id == line.id,
                             label: ChipText.label(for: line, in: lines, names: names, gradings: portfolio.gradings))
                            .id(line.id)
                    }
                }
                .padding(.horizontal, 16)
            }
            .onAppear { scrollToShown(reader, shown) }
            // The -copy launch argument chooses the line in the page's own onAppear, so the first scroll can come
            // from here too: the shown chip is scrolled to whenever the shown line changes, that choice included.
            .onChange(of: shown?.id) { scrollToShown(reader, shown) }
            // The height of one chip, so that the row takes no room from the picture above it.
            .frame(height: Self.chipWidth / SlabView.aspect)
        }
    }

    /// Scrolls the chips row to the shown chip, centered, animated unless motion is reduced.
    private func scrollToShown(_ reader: ScrollViewProxy, _ shown: CopyLine?) {
        guard let shown else { return }
        withAnimation(reduceMotion ? nil : .default) { reader.scrollTo(shown.id, anchor: .center) }
    }

    private func chip(for line: CopyLine, shown: Bool, label: String) -> some View {
        Group {
            if let grading = line.grading {
                let slab = slabLabel(for: grading)
                SlabView(label: slab, card: card, design: SlabDesign.design(for: grading, label: slab), compact: true)
            } else {
                // The condition (and the version's name when the lines span several versions) on the picture's bottom
                // edge, so that two ungraded chips never look the same. The same words as the VoiceOver label.
                CardImageView(card, size: .small, standinText: false)
                    .overlay(alignment: .bottom) { caption(label) }
            }
        }
        .frame(width: Self.chipWidth, height: Self.chipWidth / SlabView.aspect)
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(shown ? Color.accentColor : .clear, lineWidth: 2)
        }
        .onTapGesture { copies.choose(line) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(shown ? .isSelected : [])
    }

    /// What an ungraded chip says on the picture: small, on a dark pill so that it reads over any picture, and
    /// shrinking or wrapping instead of breaking the chip's layout.
    private func caption(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(2)
            .minimumScaleFactor(0.5)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .padding(.bottom, 3)
    }

    private func list(pictureHeight: CGFloat?, _ lines: [CopyLine], _ names: [String: String], _ shown: CopyLine?, _ chipsShown: Bool) -> some View {
        let count = lines.reduce(0) { $0 + $1.count }
        return List {
            if let pictureHeight {
                pictureRow(maxHeight: pictureHeight, lines, names, shown, chipsShown)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            CopiesSection(copies: copies, lines: lines, names: names, remove: ask, conditionHelp: { conditionHelp = true }, priceHelp: { priceHelp = true },
                          grade: { grading = $0 })
            if let progress = masterOf?.progress(of: card.id), !progress.complete {
                Section("Master set") {
                    ForEach([MasterText.missing(progress, all: true), MasterText.uncounted(progress, of: card)].compactMap(\.self), id: \.self) { Text(verbatim: $0) }
                }
            }
            Section {
                LabeledContent("Language", value: LanguageName.name(card.language))
                Button(action: showSet) {
                    LabeledContent("Set") {
                        HStack(spacing: 6) {
                            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing) {
                                Text.name(card.setName, in: card.language)
                                if !card.isEnglish { Text(verbatim: card.setID).font(.footnote) }
                            }
                            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .tint(.primary)
                .accessibilityHint(Text("Shows the set"))
                LabeledContent("Number", value: card.number)
            }
            prices(owned: Set(lines.map(\.version)), names)
            // One copy is removed on its line.
            if count > 1 {
                Section {
                    Button("Remove from portfolio", systemImage: "trash", role: .destructive) { ask(lines) }
                        .foregroundStyle(.red)
                }
            }
        }
        .animation(reduceMotion ? nil : .default, value: lines)
        .alert(question(lines, names), isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) {
                // Nothing is left of the card: back to where it was opened.
                if copies.remove(removing), copies.lines.isEmpty { dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(removing.reduce(0) { $0 + $1.count }) cards are removed from your portfolio.")
        }
    }

    private func ask(_ lines: [CopyLine]) {
        removing = lines
        confirmRemove = true
    }

    /// By what tells the copies from the others, when there are any.
    private func question(_ lines: [CopyLine], _ names: [String: String]) -> Text {
        // A slab is always told apart, also when it is all there is.
        let alone = lines.count <= 1
        guard removing.count == 1, let line = removing.first, !alone || line.grading != nil else { return Text("Remove \(card.name)?") }
        let what = [alone ? card.name : names[line.version] ?? line.version, line.condition.isEmpty ? "" : CardCondition.name(line.condition),
                    line.grading.map(portfolio.gradings.name) ?? "", line.grading?.number ?? ""].filter { !$0.isEmpty }
        return Text("Remove \(what.isEmpty ? card.name : what.joined(separator: ", "))?")
    }

    private func prices(owned: Set<String>, _ names: [String: String]) -> some View {
        let prices = portfolio.prices[card.id]
        return Section {
            ForEach(prices?.prices ?? [], id: \.version) { price in
                LabeledContent {
                    VStack(alignment: .trailing) {
                        Text(verbatim: priceText.amount(price) ?? PriceText.none).foregroundStyle(.primary).monospacedDigit()
                        Text(verbatim: "Cardmarket").font(.caption)
                    }
                } label: {
                    Text(verbatim: names[price.version] ?? price.version)
                        .fontWeight(owned.contains(price.version) ? .semibold : .regular)
                }
            }
            if prices == nil { Text("Price not fetched yet") } else if prices?.prices.isEmpty == true { Text("No price") }
        } header: {
            Text("Price per card")
        } footer: {
            if let day = PriceText.day(prices?.day) { Text("Prices from \(PriceText.day(day))") }
        }
    }
}
