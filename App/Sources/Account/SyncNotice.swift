import SwiftUI

extension SyncModel.Trouble {
    var text: String {
        switch self {
        case .noAnswer: String(localized: "The server doesn't answer. It goes on by itself when there is a connection.")
        case .noRoom: String(localized: "There is no more room on this device. It goes on by itself when there is.")
        case .failed: String(localized: "Something went wrong. The app tries again by itself.")
        }
    }
}

/// A calm word at the top of the portfolio when the user has to sign in again, or while their cards come for the first time.
struct SyncNotice: View {
    let sync: SyncModel
    let signIn: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if sync.signedOut {
            notice("person.crop.circle.badge.exclamationmark", Text("You have been signed out. Your changes are kept here until you sign in again.")) {
                Button("Sign in", action: signIn)
            }
        } else if sync.isFirst, let trouble = sync.trouble {
            notice("icloud.slash", Text(verbatim: trouble.text)) {
                Button("Try again") { Task { await sync.sync() } }.disabled(sync.running)
            }
        }
    }

    private func notice(_ symbol: String, _ text: Text, @ViewBuilder button: () -> some View) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Image(systemName: symbol).font(.title3).foregroundStyle(.secondary).accessibilityHidden(true)
            text.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            button().buttonStyle(.bordered).fixedSize()
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 16))
    }
}
