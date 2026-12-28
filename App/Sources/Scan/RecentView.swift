import SwiftUI

/// The cards scanned since the app was opened.
struct RecentView: View {
    let model: ScanModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let recent = model.recent
        NavigationStack {
            Group {
                if recent.isEmpty {
                    ContentUnavailableView("No scanned cards", systemImage: "viewfinder",
                                           description: Text("The cards you scan show up here."))
                } else {
                    List(recent) { scan in
                        RecentRow(model: model, scan: scan) { remove { model.remove([scan.id]) } }
                            .swipeActions {
                                Button(role: .destructive) { remove { model.remove([scan.id]) } } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                                .accessibilityLabel(Text("Remove from list"))
                            }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let count = model.lastRemoval { removed(count) }
            }
            .navigationTitle("Scanned cards")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !recent.isEmpty {
                    ToolbarItem(placement: .cancellationAction) { clearMenu(all: recent.count) }
                }
                ToolbarItem(placement: .confirmationAction) { Button(role: .close) { dismiss() } }
            }
        }
        .saveFailedAlert(model.portfolio)
    }

    private func clearMenu(all: Int) -> some View {
        let added = model.addedScans
        return Menu("Clear") {
            Section("Remove from list") {
                Button("Added cards (\(added))", systemImage: "checkmark") { remove { model.removeAdded() } }
                    .disabled(added == 0)
                Button("All cards (\(all))", systemImage: "trash") { remove { model.removeAll() } }
            }
        }
    }

    /// Says what left the list, with the way back.
    private func removed(_ count: Int) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text("\(count) cards removed from the list").font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { withAnimation(animation) { model.undoRemoval() } } label: {
                Label("Undo", systemImage: "arrow.uturn.backward").labelStyle(.titleAndIcon).font(.headline).fixedSize()
            }
            .buttonStyle(.bordered)
        }
        .padding(.leading, 18)
        .padding([.vertical, .trailing], 10)
        // It must not cover the list with very large text.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .frame(maxWidth: 560)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private var animation: Animation? { reduceMotion ? nil : .default }

    private func remove(_ change: () -> Void) {
        withAnimation(animation) { change() }
        guard let count = model.lastRemoval else { return }
        AccessibilityNotification.Announcement(String(localized: "\(count) cards removed from the list")).post()
    }
}
