import SwiftUI

/// A way of sorting that the sort menu can offer.
protocol SortChoice: RawRepresentable<String>, Hashable, CaseIterable {
    var title: LocalizedStringResource { get }
    func direction(reversed: Bool) -> LocalizedStringResource
}

struct SortMenu<Sort: SortChoice>: View {
    @Binding var order: SortOrder<Sort>

    var body: some View {
        Menu("Sort", systemImage: "arrow.up.arrow.down") {
            Picker("Sort", selection: $order.sort) {
                ForEach(Array(Sort.allCases), id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            Picker("Order", selection: $order.reversed) {
                ForEach([false, true], id: \.self) { Text(order.sort.direction(reversed: $0)).tag($0) }
            }
            .pickerStyle(.inline)
        }
        .accessibilityValue(Text(verbatim: [order.sort.title, order.sort.direction(reversed: order.reversed)]
            .map { String(localized: $0) }.joined(separator: ", ")))
    }
}
