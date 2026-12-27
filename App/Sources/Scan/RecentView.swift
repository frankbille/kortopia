import CardScanner
import SwiftUI

/// The cards scanned since the app was opened.
struct RecentView: View {
    let model: ScanModel
    @Environment(\.dismiss) private var dismiss
    @State private var added: [RecentScan.ID: Int] = [:]

    var body: some View {
        NavigationStack {
            Group {
                if model.recent.isEmpty {
                    ContentUnavailableView("Nothing scanned yet", systemImage: "viewfinder",
                                           description: Text("The cards you scan show up here."))
                } else {
                    List(model.recent) { scan in row(scan) }
                }
            }
            .navigationTitle("Scanned cards")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(role: .close) { dismiss() } }
            }
        }
        .saveFailedAlert(model.portfolio)
    }

    private func row(_ scan: RecentScan) -> some View {
        let count = added[scan.id] ?? 0
        let version = scan.version.isEmpty ? "" : "\(VersionName.names(scan.card.versions)[scan.version] ?? scan.version) · "
        return HStack(spacing: 12) {
            CardImageView(scan.card).frame(width: 46, height: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(scan.card.name).font(.headline)
                Text(verbatim: "\(scan.card.setName) · \(scan.card.displayNumber)").font(.caption).foregroundStyle(.secondary)
                Text(verbatim: version + PriceText.text(model.portfolio.prices[scan.card.id], version: scan.version))
                    .font(.subheadline)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button {
                if model.portfolio.add(scan.card, version: scan.version) != nil { added[scan.id] = count + 1 }
            } label: {
                HStack(spacing: 4) {
                    if count > 1 { Text(verbatim: "\(count)").font(.headline) }
                    Image(systemName: count > 0 ? "checkmark.circle.fill" : "plus.circle.fill").font(.title)
                }
                .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .disabled(!model.portfolio.available)
            .accessibilityLabel(count > 0 ? Text("Added (\(count))") : Text("Add"))
        }
    }
}
