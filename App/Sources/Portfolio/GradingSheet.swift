import KortopiaKit
import SwiftUI

/// What one copy is graded: the company, the grade and the number on the label. Nothing is saved before Save.
struct GradingSheet: View {
    private let copies: CardCopies
    /// As it was when it was tapped.
    private let line: CopyLine
    @State private var draft: GradingDraft
    @State private var detent = PresentationDetent.large
    @State private var help = false
    @State private var helpSheet = false
    @State private var reading = false
    /// Rises with every label that was read, for the haptic.
    @State private var read = 0
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    init(copies: CardCopies, line: CopyLine) {
        (self.copies, self.line) = (copies, line)
        _draft = State(initialValue: GradingDraft(portfolio: copies.portfolio, copy: copies.copy(of: line).id, grading: line.grading))
    }

    private var gradings: GradingList { copies.portfolio.gradings }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        companies
                        if draft.company != nil { grades }
                        number.padding(.bottom, 8).id(Self.numberPlace)
                        if draft.original != nil { remove }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                // The keyboard of an iPad on its side would cover what is said below the number.
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in showNumber(scroll) }
                .onChange(of: draft.numberIsWrong || draft.duplicate != nil) { showNumber(scroll) }
            }
            .navigationTitle("Graded")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { helpButton }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", role: .confirm) {
                        // When the portfolio has changed meanwhile, the card's page says so.
                        copies.grade(line, draft.result)
                        dismiss()
                    }
                    .disabled(!draft.canSave)
                }
            }
        }
        // Half of an iPad on its side, or half a screen of very large text, shows next to nothing.
        .presentationDetents(UIDevice.current.userInterfaceIdiom == .pad || typeSize.isAccessibilitySize ? [.large] : [.medium, .large],
                             selection: $detent)
        .sensoryFeedback(.success, trigger: read)
        .sheet(isPresented: $helpSheet) { HelpSheet(text: Self.helpText) }
        .fullScreenCover(isPresented: $reading) {
            LabelScannerView(company: draft.company, list: gradings) { found in
                draft.take(found)
                read += 1
                reading = false
            }
        }
        .onAppear(perform: launched)
    }

    private static let numberPlace = "number"

    private func showNumber(_ scroll: ScrollViewProxy) {
        if typing { withAnimation { scroll.scrollTo(Self.numberPlace, anchor: .bottom) } }
    }

    private var companies: some View {
        FlowLayout {
            ForEach(draft.companies) { company in
                chip(company.name, chosen: company.code == draft.company) { draft.choose(company: company.code) }
            }
        }
    }

    private var grades: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowLayout {
                ForEach(draft.grades) { grade in
                    chip(grade.name, chosen: grade.code == draft.grade) { draft.choose(grade: grade.code) }
                        .accessibilityLabel(Text(verbatim: [grade.name, grade.title].compactMap(\.self).joined(separator: ", ")))
                }
            }
            // Its place is kept, so that nothing moves when a grade is chosen.
            Text(verbatim: chosen ?? " ").font(.subheadline.weight(.semibold)).accessibilityHidden(chosen == nil)
        }
    }

    /// "PSA 9 · Mint".
    private var chosen: String? {
        guard let company = draft.company, let grade = draft.grade else { return nil }
        let grading = Grading(company: company, grade: grade)
        return [gradings.name(grading), gradings.title(grading)].compactMap(\.self).joined(separator: " · ")
    }

    private func chip(_ text: String, chosen: Bool, choose: @escaping () -> Void) -> some View {
        Chip(text: text, chosen: chosen) {
            typing = false
            choose()
        }
    }

    private var number: some View {
        let company = draft.company.flatMap { gradings[$0] }
        let example = company?.numberExample ?? ""
        return VStack(alignment: .leading, spacing: 6) {
            Text("Number on the label").font(.subheadline).foregroundStyle(.secondary).accessibilityHidden(true)
            HStack(spacing: 4) {
                TextField("Number on the label", text: $draft.number,
                          prompt: example.isEmpty ? Text("Optional") : Text("Optional, such as \(example)"))
                    .keyboardType(company?.onlyDigits == true ? .numberPad : .asciiCapable)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .monospacedDigit()
                    .focused($typing)
                    .accessibilityLabel(Text("Number on the label"))
                    .padding(.leading, 12)
                    .frame(minHeight: 44)
                Button {
                    typing = false
                    reading = true
                } label: {
                    Image(systemName: "barcode.viewfinder").font(.title2).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                }
                .accessibilityLabel(Text("Scan the code on the label"))
            }
            .background(.quaternary, in: .rect(cornerRadius: 12))
            if draft.numberIsWrong, let company {
                Text("Numbers from \(company.name) look like \(example)").font(.footnote).foregroundStyle(.secondary)
            }
            if let other = draft.duplicate {
                Text("This number is already on another copy: \(other.card.name)").font(.footnote).foregroundStyle(.orange)
            }
        }
    }

    private var remove: some View {
        Button(role: .destructive) {
            copies.grade(line, nil)
            dismiss()
        } label: {
            Text("Not graded").frame(maxWidth: .infinity, minHeight: 30)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(.red)
        .accessibilityLabel(Text("Remove the grading"))
    }

    private static let helpText = String(localized: "A company has judged the card, given it a grade and sealed it in a plastic case. Choose the company and the grade that are on the label.\n\nThe number is on the label too. Tap it afterwards to see the company's own page about it. A label can be copied, so compare the card and the grade with yours.\n\nThe price is the one for that company and grade, when there is one. Otherwise it is that of a card that isn't graded.")

    private var helpButton: some View {
        Button {
            typing = false
            if typeSize.isAccessibilitySize { helpSheet = true } else { help = true }
        } label: {
            Image(systemName: "questionmark")
        }
        .accessibilityLabel(Text("About graded cards"))
        .popover(isPresented: $help) {
            // Scrolls where the popover can't be as tall as the text.
            ViewThatFits(in: .vertical) {
                HelpText(text: Self.helpText).padding(16)
                ScrollView { HelpText(text: Self.helpText).padding(16) }
            }
            .frame(width: 300)
            .presentationCompactAdaptation(.popover)
        }
    }

    /// As a launch argument asks.
    private func launched() {
        guard let screen = DebugLaunch.screen, screen.hasPrefix("grading") else { return }
        let parts = DebugLaunch.grade?.split(separator: "/").map(String.init) ?? []
        if let company = parts.first { draft.choose(company: company) }
        if parts.count > 1 { draft.choose(grade: parts[1]) }
        if parts.count > 2 { draft.number = parts[2] }
        // After the sheet itself has been presented.
        Task {
            try? await Task.sleep(for: .seconds(0.8))
            if screen == "grading-help" { if typeSize.isAccessibilitySize { helpSheet = true } else { help = true } }
            if screen == "grading-code" { reading = true }
        }
    }
}

/// A choice among many, filled when it is the one.
private struct Chip: View {
    let text: String
    let chosen: Bool
    let choose: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: choose) {
            Text(verbatim: text).font(.body.weight(.semibold)).monospacedDigit()
                .padding(.horizontal, 8).padding(.vertical, 4)
                .frame(minWidth: 52, minHeight: 44)
                // The tint is light on a dark screen and dark on a light one.
                .foregroundStyle(chosen ? AnyShapeStyle(colorScheme == .dark ? .black : .white) : AnyShapeStyle(.primary))
                .background(chosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 12))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
