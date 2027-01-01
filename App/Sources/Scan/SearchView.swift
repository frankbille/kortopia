import CardScanner
import KortopiaKit
import SwiftUI

/// A card in the search's list: the picture, or a drawn stand-in where there is none, the name, and the set, number and
/// language that tell two cards without a picture apart. Shared by the search by hand and the one after "Wrong card".
struct SearchRow: View {
    let card: SavedCard
    let tap: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // With very large text the picture is above, to leave the text the whole width.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        Button(action: tap) {
            layout {
                CardImageView(card).frame(width: 46, height: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text.name(of: card).font(.headline)
                    Text(verbatim: "\(card.setLabel) · \(card.number)").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // As the sheet, which is lighter on an iPad.
        .listRowBackground(Color.clear)
        .accessibilityLabel(Text(CardLabel.list(card.spokenName, [card.setLabel, card.number])))
    }
}

/// Search for a card by hand, from the scan screen: by name, number, set and series, typed or chosen from the lists.
/// The same rules and rows as the search after "Wrong card". A chosen card becomes the result on the panel.
struct SearchView: View {
    let model: ScanModel
    /// The search and the typed text belong to the presenter, so that they survive the sheet becoming a full
    /// screen cover and back when the width crosses 700 points.
    let search: CardSearch
    @Binding var text: String
    /// The width the view has: the lists sit beside each other where there is room, also in landscape on an iPad.
    @State private var width = 0.0

    init(model: ScanModel, search: CardSearch, text: Binding<String>) {
        self.model = model
        self.search = search
        _text = text
    }

    private var compact: Bool { width < 700 }

    var body: some View {
        NavigationStack {
            Group {
                if compact { phone } else { pad }
            }
            .navigationTitle("Search for a card")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Name, number, set or series"))
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { model.searching = false } }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task { await search.reload() }
        .task(id: text) { await search.search(text) }
        .task { await search.follow() }
        #if DEBUG
        .task { await debugChoices() }
        #endif
    }

    /// A phone: what is chosen, to take away, then the lists to choose from, or the cards found.
    private var phone: some View {
        List {
            chosen
            if text.isEmpty && search.chosenSet == nil {
                NavigationLink {
                    SeriesList(search: search)
                } label: {
                    LabeledContent("Series", value: search.chosenSeries ?? String(localized: "All series"))
                }
                Section("Sets") {
                    ForEach(search.sets) { set in
                        Button { Task { await search.choose(set: set) } } label: { SetRow(set: set) }
                            .buttonStyle(.plain)
                    }
                }
            } else {
                results
            }
        }
        .listStyle(.plain)
    }

    /// An iPad: the series, the sets and the cards beside each other, also in landscape.
    private var pad: some View {
        HStack(spacing: 0) {
            List(selection: seriesSelection) {
                Section("Series") {
                    ForEach(search.series) { series in
                        Text(verbatim: series.name).tag(series.name)
                    }
                }
            }
            .listStyle(.plain)
            .frame(minWidth: 170, maxWidth: 230)
            Divider()
            List(selection: setSelection) {
                Section("Sets") {
                    ForEach(search.sets) { set in
                        SetRow(set: set).tag(set.id)
                    }
                }
            }
            .listStyle(.plain)
            .frame(minWidth: 200, maxWidth: 280)
            Divider()
            List {
                chosen
                results
            }
            .listStyle(.plain)
            .overlay {
                if text.isEmpty && search.chosenSet == nil {
                    ContentUnavailableView("Choose a set or type a name", systemImage: "magnifyingglass")
                }
            }
        }
    }

    private var seriesSelection: Binding<String?> {
        Binding(get: { search.chosenSeries }, set: { newValue in Task { await search.choose(series: newValue) } })
    }

    private var setSelection: Binding<String?> {
        Binding(get: { search.chosenSet?.id }, set: { newValue in
            Task { await search.choose(set: search.sets.first { $0.id == newValue }) }
        })
    }

    /// What is chosen, easy to see and to take away again.
    @ViewBuilder private var chosen: some View {
        if search.chosenSeries != nil || search.chosenSet != nil {
            Section {
                if let series = search.chosenSeries {
                    Button { Task { await search.choose(series: nil) } } label: {
                        Chip(prefix: "Series", name: series)
                    }
                    .accessibilityHint(Text("Remove"))
                }
                if let set = search.chosenSet {
                    Button { Task { await search.choose(set: nil) } } label: {
                        Chip(prefix: "Set", name: set.name)
                    }
                    .accessibilityHint(Text("Remove"))
                }
            }
        }
    }

    @ViewBuilder private var results: some View {
        if !text.isEmpty || search.chosenSet != nil {
            Section {
                ForEach(search.cards, id: \.id) { card in
                    SearchRow(card: card) { model.pickByHand(card) }
                }
                if search.cards.isEmpty {
                    if search.loading {
                        ProgressView()
                    } else if !text.isEmpty, search.searched == text {
                        ContentUnavailableView.search(text: text)
                    } else if search.chosenSet != nil, text.isEmpty {
                        ContentUnavailableView("That set isn't in Kortopia", systemImage: "questionmark.square.dashed")
                    }
                }
            }
        }
    }

    #if DEBUG
    /// `-screen search-chosen`: with a series and a set chosen, for a picture without tapping.
    private func debugChoices() async {
        guard DebugLaunch.screen == "search-chosen" else { return }
        await search.reload()
        let series = search.series.first { $0.name == "Moss" } ?? search.series.first
        if let series { await search.choose(series: series.name) }
        let set = search.sets.first { $0.id == "en/moss1" } ?? search.sets.first
        if let set { await search.choose(set: set) }
    }
    #endif
}

/// What is chosen, with what it is, and a way to take it away.
private struct Chip: View {
    let prefix: LocalizedStringResource
    let name: String

    var body: some View {
        // Beside each other while they fit, each in its own width, and on a row of its own when they don't: at the
        // largest text nothing is squeezed until it breaks inside a word. The prefix never breaks at all.
        FlowLayout(spacing: 6) {
            Text(prefix).foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: true)
            Text(verbatim: name)
            Image(systemName: "xmark.circle.fill").foregroundStyle(.tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}

/// The series to choose from, on a phone.
private struct SeriesList: View {
    let search: CardSearch
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List(selection: Binding(get: { search.chosenSeries }, set: { _ in })) {
            ForEach(search.series) { series in
                Button {
                    Task {
                        await search.choose(series: series.name == search.chosenSeries ? nil : series.name)
                        dismiss()
                    }
                } label: {
                    LabeledContent(series.name, value: "\(series.sets)")
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .tag(series.name)
            }
        }
        .navigationTitle("Series")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A set in the lists: its name, and for one not in English the language and the code printed on the cards, so that two
/// with the same name are told apart.
private struct SetRow: View {
    let set: CardSearch.SetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: set.name).font(.headline)
            line.font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    /// One text, so that it wraps as a sentence and not piece by piece.
    private var line: Text {
        var prefix = ""
        if let english = set.englishName { prefix += "\(english) · " }
        if set.language != "en" { prefix += "\(LanguageName.name(set.language)) · \(set.code) · " }
        if let released { prefix += "\(released) · " }
        return Text("\(prefix)\(set.cards) cards")
    }

    /// The day it came out, as the app writes days.
    private var released: String? {
        PriceText.day(set.releaseDate).map { PriceText.day($0) }
    }
}
