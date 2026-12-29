import KortopiaKit
import SwiftUI

/// Who is signed in, whether everything has been sent, and the way out.
struct AccountView: View {
    let home: Home
    let signOut: () async -> Void
    /// Set while signing in again.
    @State var again: SignInModel?
    @State private var askSignOut = false
    @State private var leaving = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.returns) private var returns

    var body: some View {
        let sync = home.sync, unsent = home.portfolio.unsent
        NavigationStack {
            List {
                Section {
                    LabeledContent("User", value: home.account.user.username)
                    LabeledContent("Server", value: home.account.server.name)
                }
                Section {
                    LabeledContent("Last updated") {
                        if sync.running {
                            ProgressView()
                        } else if let updated = sync.updated {
                            Text(verbatim: updated.formatted(.relative(presentation: .named)))
                        } else {
                            Text("Never")
                        }
                    }
                    if let unsent, unsent > 0 {
                        LabeledContent("Waiting to be sent") { Text("\(unsent) cards") }
                    }
                } footer: {
                    if sync.signedOut {
                        Text("You have been signed out. Your changes are kept here until you sign in again.")
                    } else if let trouble = sync.trouble {
                        Text(verbatim: trouble.text)
                    }
                }
                Section {
                    if sync.signedOut { Button("Sign in again") { again = home.signInAgain() } }
                    Button("Sign out", role: .destructive) { askSignOut = true }
                        .foregroundStyle(.red)
                }
                .disabled(leaving)
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(role: .close) { dismiss() } }
            }
            .navigationDestination(item: $again) { SignInView(model: $0) }
            .alert("Sign out?", isPresented: $askSignOut) {
                Button("Sign out", role: .destructive) {
                    leaving = true
                    Task { await signOut() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                switch sync.loss {
                case .nothing: Text("Your cards are removed from this device. They are still on the server.")
                case .cards(let count): Text("Changes to \(count) cards haven't been sent to the server. They are lost if you sign out now.")
                case .unknown: Text("Your cards are removed from this device, and the server can't be asked right now whether it has them all.")
                }
            }
        }
        // Whether everything is on the server, before somebody signs out.
        .task { if again == nil { await sync.sync() } }
        .onChange(of: again?.finished) { if again?.finished == true { dismiss() } }
        // Not in the middle of signing in, which can take the user to another app for a code.
        .onChange(of: returns) { if again == nil { dismiss() } }
    }
}

extension SyncModel.Trouble {
    var text: String {
        switch self {
        case .noAnswer: String(localized: "The server doesn't answer. It goes on by itself when there is a connection.")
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
