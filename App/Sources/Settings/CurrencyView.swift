import SwiftUI

/// Which currency prices are shown in.
struct CurrencyView: View {
    @Bindable var currency: CurrencyModel
    @Environment(\.locale) private var locale

    var body: some View {
        let others = currency.others(locale)
        List {
            Section {
                picker {
                    row(Text("Automatic"), currency.automatic(locale).name).tag(String?.none)
                }
            } footer: {
                CurrencyNote(note: currency.note(locale))
            }
            Section { picker { options(currency.usual(locale)) } }
            if !others.isEmpty {
                Section { picker { options(others) } }
            }
        }
        .navigationTitle("Currency")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// One choice, in several sections.
    private func picker(@ViewBuilder _ rows: () -> some View) -> some View {
        Picker("Currency", selection: $currency.choice, content: rows)
            .pickerStyle(.inline)
            .labelsHidden()
    }

    private func options(_ offers: [CurrencyModel.Offer]) -> some View {
        ForEach(offers) { row(Text(verbatim: $0.name), $0.code).tag(String?.some($0.code)) }
    }

    /// The second line under the first, which leaves the checkmark its place also with very large text.
    private func row(_ name: Text, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            name
            Text(verbatim: detail).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// How old the rates are, or why prices are in euro.
struct CurrencyNote: View {
    let note: CurrencyModel.Note?

    var body: some View {
        switch note {
        case .from(let day): Text("The European Central Bank's exchange rates from \(PriceText.day(day.date)).")
        case .waiting: Text("Prices are shown in euros until the exchange rates have come.")
        case .missing(let name): Text("There is no exchange rate for \(name), so prices are shown in euros.")
        case nil: EmptyView()
        }
    }
}
