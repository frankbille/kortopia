import AuthenticationServices
import KortopiaKit
import SwiftUI

/// The first thing the app shows: which server, and then signing in to it. Also shown when a session has ended.
struct SignInView: View {
    let model: SignInModel
    @Environment(\.webAuthenticationSession) private var window
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                header
                VStack(spacing: 14) {
                    switch model.step {
                    case .address:
                        if model.again == nil { address }
                    case .providers(_, let providers):
                        ForEach(providers) { provider in
                            Button { signIn(with: provider) } label: { label(Text("Sign in with \(provider.name)")) }
                                .buttonStyle(.borderedProminent)
                        }
                        if model.again == nil {
                            Button("Another server") { model.changeAddress() }
                                .padding(.top, 6)
                        }
                    }
                    if model.busy { ProgressView().padding(.top, 6) }
                    if let trouble = model.trouble {
                        Label { Text(text(trouble)) } icon: { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) }
                            .font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityAddTraits(.updatesFrequently)
                        if model.step == .address, model.again != nil {
                            Button("Try again") { Task { await model.connect() } }
                        }
                    }
                }
                // The accent is light on a dark screen and dark on a light one.
                .foregroundStyle(.primary)
                .controlSize(.large)
                .disabled(model.busy)
            }
            .frame(maxWidth: 440)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollDismissesKeyboard(.interactively)
        .task { if model.again != nil, model.step == .address { await model.connect() } }
        .onChange(of: model.trouble) {
            if let trouble = model.trouble { AccessibilityNotification.Announcement(text(trouble)).post() }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            Image(systemName: model.again == nil ? "square.stack" : "person.crop.circle").font(.system(size: 54)).foregroundStyle(.tint)
                .accessibilityHidden(true)
            if let again = model.again {
                Text("Sign in again").font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text("You were signed in as \(again.user.username). Your cards are still here, and what you have changed is sent when you have signed in.")
                    .foregroundStyle(.secondary)
            } else {
                Text(verbatim: "Kortopia").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                switch model.step {
                case .address: Text("Which server are your cards on?").foregroundStyle(.secondary)
                case .providers(let server, _): Text(verbatim: server.name).foregroundStyle(.secondary)
                }
            }
        }
        .multilineTextAlignment(.center)
    }

    @ViewBuilder private var address: some View {
        @Bindable var model = model
        TextField("Server address", text: $model.typed)
            .textContentType(.URL)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.continue)
            .focused($typing)
            .onSubmit(connect)
            .padding(14)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 14))
        Button(action: connect) { label(Text("Continue")) }
            .buttonStyle(.borderedProminent)
            .disabled(model.typed.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    private func label(_ text: Text) -> some View {
        text.font(.headline).foregroundStyle(Color(.systemBackground)).frame(maxWidth: .infinity)
    }

    private func connect() {
        typing = false
        Task { await model.connect() }
    }

    private func signIn(with provider: SignInProvider) {
        Task {
            await model.signIn(with: provider) { url in
                do {
                    // Private: the window remembers nobody, so that on a shared iPad the next one isn't signed in as the one before.
                    return try await window.authenticate(using: url, callback: .customScheme(SignIn.callbackScheme),
                                                         preferredBrowserSession: .ephemeral, additionalHeaderFields: [:])
                } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                    throw SignInError.cancelled
                } catch {
                    throw SignInError.failed
                }
            }
        }
    }

    private func text(_ trouble: SignInModel.Trouble) -> String {
        switch trouble {
        case .notAnAddress: String(localized: "That can't be the address of a server. Check it for typing mistakes.")
        case .signIn(.noAnswer): String(localized: "The server doesn't answer. Check the address and your connection.")
        case .signIn(.notAServer): String(localized: "There is no Kortopia server at that address.")
        case .signIn(.newerServer): String(localized: "The server is newer than the app. Update the app.")
        case .signIn(.noProviders): String(localized: "The server has no way to sign in yet. It has to be set up first.")
        case .signIn(.noUser): String(localized: "You don't have a user on this server. Ask the one who runs it.")
        case .signIn(.notInGroup): String(localized: "You don't have access to this server. Ask the one who runs it.")
        case .signIn(.tooManyAttempts): String(localized: "Too many tries. Wait a little and try again.")
        case .signIn(.failed), .signIn(.cancelled): String(localized: "You weren't signed in. Try again.")
        case .anotherUser: String(localized: "That is another user. Sign in as \(model.again?.user.username ?? ""), or sign out first.")
        case .notSaved: String(localized: "The sign-in couldn't be saved. Try again.")
        }
    }
}
