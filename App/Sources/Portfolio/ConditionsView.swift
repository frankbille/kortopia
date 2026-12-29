import KortopiaKit
import SwiftUI

/// The condition of each copy of a card that we have several of.
struct ConditionsView: View {
    let portfolio: Portfolio
    let id: PortfolioEntry.ID
    @State private var help = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let entry = portfolio.current(id)
        List {
            if let entry {
                // Oldest first, so that another copy comes at the end.
                let copies = Array(entry.copies.reversed())
                if entry.quantity > 1 {
                    Section {
                        row(Text("All \(entry.quantity) cards"), copies, in: entry)
                    }
                }
                Section {
                    // By the copy: a row stays where it is when its condition changes.
                    ForEach(Array(copies.enumerated()), id: \.element.id) { index, copy in
                        row(Text("Card \(index + 1)"), [copy], in: entry)
                    }
                }
            }
        }
        .navigationTitle("Condition")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $help) { ConditionHelp() }
        .onChange(of: entry == nil, initial: true) { if entry == nil { dismiss() } }
    }

    private func row(_ title: Text, _ copies: [PortfolioCopy], in entry: PortfolioEntry) -> some View {
        let codes = Set(copies.map(\.condition))
        return ConditionMenu(title: title, condition: codes.count == 1 ? codes.first : nil, help: { help = true }) {
            portfolio.setCondition($0, of: copies, in: entry)
        }
    }
}
