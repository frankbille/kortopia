import KortopiaKit
import SwiftUI

/// Who is signed in, whether everything has been sent and the way out, and what there is to know about the app and its data on the phone.
struct SettingsView: View {
    @Bindable var home: Home
    let signOut: () async -> Void
    @State private var askSignOut = false
    @State private var leaving = false
    @State private var askDelete = false
    @State private var results = ScanResultsPrompt()
    @State private var path: [Page] = []
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @Environment(\.returns) private var returns
    @Environment(\.openURL) private var openURL

    private enum Page: Hashable { case currency }

    var body: some View {
        let sync = home.sync, unsent = home.portfolio.unsent, settings = home.settings
        NavigationStack(path: $path) {
            ScrollViewReader { list in
                List {
                    Section {
                        user
                        LabeledContent("Server", value: home.account.server.name)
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
                    } header: {
                        Text("Account")
                    } footer: {
                        if sync.signedOut {
                            Text("You have been signed out. Your changes are kept here until you sign in again.")
                        } else if let trouble = sync.trouble {
                            Text(verbatim: trouble.text)
                        }
                    }
                    Section {
                        if sync.signedOut { Button("Sign in again") { home.signInAgain() } }
                        Button("Sign out", role: .destructive) { askSignOut = true }
                            .foregroundStyle(.red)
                    }
                    .disabled(leaving)
                    Section {
                        NavigationLink(value: Page.currency) { LabeledContent("Currency", value: home.currency.title(locale)) }
                        language
                    } footer: {
                        // Only while prices are waiting for the rates. How old they are is on the currency's own screen.
                        if home.currency.note(locale) == .waiting { CurrencyNote(note: .waiting) }
                    }
                    pictures(settings)
                    scans(settings)
                    about(settings)
                    sources
                }
                // Set by a launch argument, for a screenshot of what is further down.
                .task {
                    guard DebugLaunch.section == "scans" else { return }
                    try? await Task.sleep(for: .milliseconds(500))
                    list.scrollTo("scans", anchor: .top)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(role: .close) { dismiss() } }
            }
            .navigationDestination(for: Page.self) { _ in CurrencyView(currency: home.currency) }
            .navigationDestination(item: $home.again) { SignInView(model: $0) }
            .modifier(ScanResultsAlerts(results: home.results, prompt: $results))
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
            .alert("Delete the card pictures?", isPresented: $askDelete) {
                Button("Delete", role: .destructive) { Task { await settings.deletePictures() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("They are downloaded again when they are needed. Until then, cards show their name and number.")
            }
        }
        .task { home.picture.look(.settings) }
        // Whether everything is on the server, before somebody signs out.
        .task { if home.again == nil { await sync.sync() } }
        .task { await settings.load() }
        .task { await home.results.refresh() }
        // Set here and not from the start, so that the push happens.
        .onAppear { if DebugLaunch.screen == "currency" { path = [.currency] } }
        .onChange(of: home.again?.finished) { if home.again?.finished == true { dismiss() } }
        // Not in the middle of signing in, which can take the user to another app for a code.
        .onChange(of: returns) { if home.again == nil { dismiss() } }
    }

    private var user: some View {
        let name = home.account.user.username
        return HStack(spacing: 12) {
            UserBadge(size: 52)
            Text(verbatim: name).font(.title3.weight(.semibold))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("User"))
        .accessibilityValue(Text(verbatim: name))
    }

    /// iOS has the setting, on the app's own page in Settings.
    private var language: some View {
        let code = Bundle.main.preferredLocalizations.first ?? "en", locale = Locale(identifier: code)
        let name = locale.localizedString(forIdentifier: code) ?? code, shown = name.prefix(1).uppercased(with: locale) + name.dropFirst()
        return Button {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        } label: {
            LabeledContent {
                HStack(spacing: 6) {
                    Text(verbatim: shown)
                    Image(systemName: "arrow.up.forward").font(.footnote).accessibilityHidden(true)
                }
                // Not the button's own colour.
                .foregroundStyle(Color.secondary)
            } label: {
                Text("Language").foregroundStyle(Color.primary)
            }
        }
        .accessibilityLabel("Language")
        .accessibilityValue(Text(verbatim: shown))
        .accessibilityHint("Opens the Settings app")
    }

    private func pictures(_ settings: SettingsModel) -> some View {
        Section {
            LabeledContent("Card pictures") {
                if settings.deleting {
                    ProgressView().accessibilityLabel("Deleting")
                } else if let size = settings.pictures {
                    if size.bytes == 0 { Text("None") } else { Text(verbatim: size.bytes.formatted(.byteCount(style: .file))) }
                } else {
                    ProgressView().accessibilityLabel("Counting")
                }
            }
            let none = settings.pictures?.files == 0 || settings.deleting
            Button("Delete card pictures", role: .destructive) { askDelete = true }
                .foregroundStyle(none ? Color(.tertiaryLabel) : .red)
                .disabled(none)
        }
    }

    private func scans(_ settings: SettingsModel) -> some View {
        Section {
            LabeledContent("Saved scans") {
                if let size = settings.scans {
                    if size.files == 0 { Text("None") } else { Text(verbatim: "\(size.files.formatted()) (\(size.bytes.formatted(.byteCount(style: .file))))") }
                } else {
                    ProgressView().accessibilityLabel("Counting")
                }
            }
            .id("scans")
            if home.results.isShown { ScanResultsRows(results: home.results, prompt: $results) }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Pictures of the latest scans, for making the scanner better. They never leave this device by themselves.")
                if home.results.isOn && home.results.isClosed { Text("The server doesn't take results right now.") }
            }
        }
    }

    private func about(_ settings: SettingsModel) -> some View {
        Section("About") {
            LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
            if let known = settings.known {
                LabeledContent("Cards in the scanner", value: known.cards.formatted())
                LabeledContent("Newest set") { Text(verbatim: known.newestSet) }
            }
        }
    }

    private var sources: some View {
        Section {
            source("Card data", "TCGdex")
            source("Pictures", "TCGdex, CardCorpus, pokemontcg.io")
            source("Prices", "Cardmarket")
            source("Exchange rates", String(localized: "European Central Bank"))
        } header: {
            Text("Sources")
        } footer: {
            Text("Kortopia is not made or approved by Nintendo or The Pokémon Company.")
        }
    }

    private func source(_ what: LocalizedStringKey, _ names: String) -> some View {
        LabeledContent(what) { Text(verbatim: names) }
    }
}
